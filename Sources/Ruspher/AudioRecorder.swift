import AudioToolbox
import AVFoundation
import CoreAudio

/// Captures the microphone at the hardware rate, downmixes multichannel input
/// to mono, and incrementally resamples to 16 kHz Float32 PCM.
final class AudioRecorder {
    /// Long-form inference is supported, but a single dictation is capped so a
    /// forgotten hotkey cannot grow the in-memory PCM buffer without bound.
    static let maxRecordingSeconds: TimeInterval = 300

    struct Capture {
        let samples16k: [Float]
        let sourceSampleRate: Double
        let durationSeconds: TimeInterval
        let error: Error?
    }

    private let audioQueue = DispatchQueue(label: "dev.ruspher.audio", qos: .userInteractive)
    private let resamplerQueue = DispatchQueue(label: "dev.ruspher.audio.resample", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var resampler: StreamingAudioResampler?
    private var nativeRate: Double = 48_000
    private var activeToken: UUID?
    private var _isRecording = false

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRecording
    }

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
        resampler = nil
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

            let streamResampler: StreamingAudioResampler
            do {
                streamResampler = try StreamingAudioResampler(
                    sourceRate: format.sampleRate,
                    targetRate: AudioResampler.targetSampleRate,
                    maxDurationSeconds: Self.maxRecordingSeconds
                )
            } catch {
                Log.write("audio: failed to init resampler rate=\(format.sampleRate) error=\(error.localizedDescription)")
                self.clearTokenIfMatching(token)
                DispatchQueue.main.async {
                    self.onError?(L10n.tr("overlay.mic_error"))
                    completion?(false)
                }
                return
            }

            self.lock.lock()
            self.nativeRate = format.sampleRate
            self.resampler = streamResampler
            self.lock.unlock()

            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                guard let self else { return }
                guard let copy = Self.copyBuffer(buffer) else { return }

                self.resamplerQueue.async { [weak self] in
                    guard let self else { return }
                    var level: Float?
                    self.lock.lock()
                    if self.activeToken == token, let resampler = self.resampler {
                        level = resampler.append(buffer: copy)
                    }
                    self.lock.unlock()

                    if let level {
                        DispatchQueue.main.async { self.onLevel?(level) }
                    }
                }
            }

            engine.prepare()

            self.lock.lock()
            let shouldStart = (self.activeToken == token)
            self.lock.unlock()
            guard shouldStart else {
                input.removeTap(onBus: 0)
                self.lock.lock()
                if self.resampler === streamResampler {
                    self.resampler = nil
                }
                self.lock.unlock()
                DispatchQueue.main.async { completion?(false) }
                return
            }

            do {
                try engine.start()
                self.engine = engine
                self.lock.lock()
                let stillRecording = (self.activeToken == token)
                self._isRecording = stillRecording
                self.lock.unlock()
                if !stillRecording {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                    self.engine = nil
                    self.lock.lock()
                    if self.resampler === streamResampler {
                        self.resampler = nil
                    }
                    self.lock.unlock()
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

    func stop(completion: @escaping (Capture) -> Void) {
        lock.lock()
        let wasActive = (activeToken != nil)
        activeToken = nil
        _isRecording = false
        let fallbackRate = nativeRate
        lock.unlock()

        guard wasActive else {
            completion(Capture(samples16k: [], sourceSampleRate: fallbackRate, durationSeconds: 0, error: nil))
            return
        }

        audioQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async {
                    completion(Capture(samples16k: [], sourceSampleRate: fallbackRate, durationSeconds: 0, error: nil))
                }
                return
            }
            if let engine = self.engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                self.engine = nil
            }

            // Drain any already-enqueued tap buffers before flushing the resampler.
            self.resamplerQueue.async { [weak self] in
                guard let self else {
                    DispatchQueue.main.async {
                        completion(Capture(samples16k: [], sourceSampleRate: fallbackRate, durationSeconds: 0, error: nil))
                    }
                    return
                }

                self.lock.lock()
                let activeResampler = self.resampler
                let rate = self.nativeRate
                self.resampler = nil
                self.lock.unlock()

                let capture: Capture
                if let activeResampler {
                    let duration = activeResampler.sourceRate > 0
                        ? Double(activeResampler.inputFramesProcessed) / activeResampler.sourceRate
                        : 0
                    do {
                        let samples = try activeResampler.finish()
                        capture = Capture(samples16k: samples, sourceSampleRate: rate, durationSeconds: duration, error: nil)
                    } catch {
                        capture = Capture(samples16k: [], sourceSampleRate: rate, durationSeconds: duration, error: error)
                    }
                } else {
                    capture = Capture(samples16k: [], sourceSampleRate: rate, durationSeconds: 0, error: nil)
                }

                DispatchQueue.main.async {
                    completion(capture)
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        activeToken = nil
        _isRecording = false
        let oldResampler = resampler
        resampler = nil
        lock.unlock()

        resamplerQueue.async {
            oldResampler?.reset()
        }

        audioQueue.async { [weak self] in
            guard let self, let engine = self.engine else { return }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
    }

    private func clearTokenIfMatching(_ token: UUID) {
        lock.lock()
        var oldResampler: StreamingAudioResampler?
        if activeToken == token {
            activeToken = nil
            _isRecording = false
            oldResampler = resampler
            resampler = nil
        }
        lock.unlock()
        if let oldResampler {
            resamplerQueue.async {
                oldResampler.reset()
            }
        }
    }

    private static func copyBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frameCount = source.frameLength
        guard frameCount > 0,
              let srcChannels = source.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: frameCount),
              let dstChannels = copy.floatChannelData else {
            return nil
        }
        copy.frameLength = frameCount
        let channelCount = Int(source.format.channelCount)
        let frames = Int(frameCount)
        for ch in 0..<channelCount {
            dstChannels[ch].update(from: srcChannels[ch], count: frames)
        }
        return copy
    }
}
