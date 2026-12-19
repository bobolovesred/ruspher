import AudioToolbox
import AVFoundation
import CoreAudio

/// Captures the microphone at the hardware rate, keeps mono float32 samples and
/// resamples to 16 kHz on stop (what GigaAM expects).
final class AudioRecorder {
    /// Long-form inference is supported, but a single dictation is capped so a
    /// forgotten hotkey cannot grow the in-memory PCM buffer without bound.
    static let maxRecordingSeconds: TimeInterval = 300

    struct RawCapture {
        let samples: [Float]
        let sampleRate: Double

        var durationSeconds: TimeInterval {
            sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        }
    }

    private let audioQueue = DispatchQueue(label: "dev.ruspher.audio", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var rawSamples: [Float] = []
    private var nativeRate: Double = 48_000
    private var maxRawSamples = 0
    private var activeToken: UUID?

    private(set) var isRecording = false

    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?

    func start(preferredDeviceUID: String? = nil, completion: ((Bool) -> Void)? = nil) {
        let token = UUID()
        lock.lock()
        guard activeToken == nil else {
            lock.unlock()
            completion?(false)
            return
        }
        activeToken = token
        rawSamples.removeAll(keepingCapacity: true)
        lock.unlock()

        audioQueue.async { [weak self] in
            guard let self else { return }

            self.lock.lock()
            let stillActive = (self.activeToken == token)
            self.lock.unlock()
            guard stillActive else {
                DispatchQueue.main.async { completion?(false) }
                return
            }

            // Fresh engine per recording picks up hardware input changes (AirPods, USB mics).
            let engine = AVAudioEngine()
            let input = engine.inputNode

            if let uid = preferredDeviceUID, !uid.isEmpty {
                if var deviceID = AudioInputDevice.deviceID(forUID: uid),
                   let audioUnit = input.audioUnit {
                    let status = AudioUnitSetProperty(
                        audioUnit,
                        kAudioOutputUnitProperty_CurrentDevice,
                        kAudioUnitScope_Global,
                        0,
                        &deviceID,
                        UInt32(MemoryLayout<AudioDeviceID>.size)
                    )
                    if status != noErr {
                        Log.write("audio: failed to select input device uid=\(uid) status=\(status), falling back to default")
                    }
                } else {
                    Log.write("audio: preferred input device uid=\(uid) not connected, using default")
                }
            }

            let format = input.outputFormat(forBus: 0)

            guard format.sampleRate > 0, format.channelCount > 0 else {
                self.clearTokenIfMatching(token)
                DispatchQueue.main.async {
                    self.onError?(L10n.tr("overlay.no_mic"))
                    completion?(false)
                }
                return
            }

            self.lock.lock()
            self.nativeRate = format.sampleRate
            self.maxRawSamples = Int(format.sampleRate * Self.maxRecordingSeconds)
            self.lock.unlock()

            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                guard let self, let channel = buffer.floatChannelData?[0] else { return }
                let count = Int(buffer.frameLength)
                if count == 0 { return }

                let chunk = Array(UnsafeBufferPointer(start: channel, count: count))

                self.lock.lock()
                if self.activeToken == token {
                    let remaining = max(0, self.maxRawSamples - self.rawSamples.count)
                    if remaining > 0 {
                        if chunk.count <= remaining {
                            self.rawSamples.append(contentsOf: chunk)
                        } else {
                            self.rawSamples.append(contentsOf: chunk.prefix(remaining))
                        }
                    }
                }
                self.lock.unlock()

                let level = Self.level(from: chunk)
                DispatchQueue.main.async { self.onLevel?(level) }
            }

            engine.prepare()

            self.lock.lock()
            let shouldStart = (self.activeToken == token)
            self.lock.unlock()
            guard shouldStart else {
                input.removeTap(onBus: 0)
                DispatchQueue.main.async { completion?(false) }
                return
            }

            do {
                try engine.start()
                self.engine = engine
                self.lock.lock()
                let stillRecording = (self.activeToken == token)
                self.isRecording = stillRecording
                self.lock.unlock()
                if !stillRecording {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                    self.engine = nil
                }
                DispatchQueue.main.async { completion?(stillRecording) }
            } catch {
                input.removeTap(onBus: 0)
                self.clearTokenIfMatching(token)
                DispatchQueue.main.async {
                    self.onError?(L10n.tr("overlay.mic_error"))
                    completion?(false)
                }
            }
        }
    }

    func stopRaw(completion: @escaping (RawCapture) -> Void) {
        lock.lock()
        let wasActive = (activeToken != nil)
        activeToken = nil
        isRecording = false
        let fallbackRate = nativeRate
        lock.unlock()

        guard wasActive else {
            completion(RawCapture(samples: [], sampleRate: fallbackRate))
            return
        }

        audioQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(RawCapture(samples: [], sampleRate: fallbackRate)) }
                return
            }
            if let engine = self.engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                self.engine = nil
            }

            self.lock.lock()
            let captured = self.rawSamples
            let rate = self.nativeRate
            self.rawSamples.removeAll(keepingCapacity: false)
            self.lock.unlock()

            DispatchQueue.main.async {
                completion(RawCapture(samples: captured, sampleRate: rate))
            }
        }
    }

    static func resampleTo16kHz(_ capture: RawCapture) -> [Float] {
        resample(capture.samples, from: capture.sampleRate, to: 16_000)
    }

    func cancel() {
        lock.lock()
        activeToken = nil
        isRecording = false
        rawSamples.removeAll(keepingCapacity: false)
        lock.unlock()

        audioQueue.async { [weak self] in
            guard let self, let engine = self.engine else { return }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
    }

    private func clearTokenIfMatching(_ token: UUID) {
        lock.lock()
        if activeToken == token {
            activeToken = nil
            isRecording = false
        }
        lock.unlock()
    }

    // MARK: - Helpers

    private static func level(from samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for value in samples { sum += value * value }
        let rms = sqrt(sum / Float(samples.count))
        let db = 20 * log10(max(rms, 1e-7))
        // Gate quiet-room floor (-45 dB) and reach full dynamic range across
        // normal conversational laptop mic levels (-45..-14 dB).
        let normalized = max(0, min(1, (db + 45) / 31))
        return pow(normalized, 1.15)
    }

    private static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !input.isEmpty else { return [] }
        guard abs(sourceRate - targetRate) > 1 else { return input }

        guard
            let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
            let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
            let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(input.count))
        else {
            return input
        }

        sourceBuffer.frameLength = AVAudioFrameCount(input.count)
        input.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress {
                sourceBuffer.floatChannelData![0].update(from: base, count: input.count)
            }
        }

        let ratio = targetRate / sourceRate
        let capacity = AVAudioFrameCount(Double(input.count) * ratio + 4096)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return input
        }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }

        if let error {
            print("Ruspher: resample error: \(error)")
            return input
        }
        if status == .error || outputBuffer.frameLength == 0 {
            return input
        }

        let frames = Int(outputBuffer.frameLength)
        guard let channel = outputBuffer.floatChannelData?[0] else { return input }
        return Array(UnsafeBufferPointer(start: channel, count: frames))
    }
}
