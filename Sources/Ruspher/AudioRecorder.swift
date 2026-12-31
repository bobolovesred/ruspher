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

    /// Owns one recording's resampler and engine. Kept alive by queued tap
    /// blocks so a subsequent `stop()` drains exactly the right session even if
    /// a new recording starts immediately afterwards.
    private final class RecordingState {
        let token: UUID
        let resampler: StreamingAudioResampler
        let rate: Double
        var acceptingBuffers = true
        var engine: AVAudioEngine?

        init(token: UUID, resampler: StreamingAudioResampler, rate: Double) {
            self.token = token
            self.resampler = resampler
            self.rate = rate
        }
    }

    private let audioQueue = DispatchQueue(label: "dev.ruspher.audio", qos: .userInteractive)
    private let resamplerQueue = DispatchQueue(label: "dev.ruspher.audio.resample", qos: .userInitiated)
    private let lock = NSLock()
    private var currentState: RecordingState?
    private var activeToken: UUID?
    private var lastNativeRate: Double = 48_000
    private var _isRecording = false

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRecording
    }

    /// Callbacks carry the recording token so stale events from a cancelled or
    /// replaced recording can be ignored by the consumer.
    var onLevel: ((UUID, Float) -> Void)?
    var onError: ((UUID, String) -> Void)?

    /// Starts a recording and returns its unique token. Completion is always
    /// delivered on the main queue.
    @discardableResult
    func start(preferredDeviceUID: String? = nil, completion: ((UUID, Bool) -> Void)? = nil) -> UUID {
        let token = UUID()
        lock.lock()
        guard activeToken == nil else {
            lock.unlock()
            DispatchQueue.main.async { completion?(token, false) }
            return token
        }
        activeToken = token
        _isRecording = false
        lock.unlock()

        audioQueue.async { [weak self] in
            guard let self else { return }

            self.lock.lock()
            let stillActive = (self.activeToken == token)
            self.lock.unlock()
            guard stillActive else {
                DispatchQueue.main.async { completion?(token, false) }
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
                    self.onError?(token, L10n.tr("overlay.no_mic"))
                    completion?(token, false)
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
                    self.onError?(token, L10n.tr("overlay.mic_error"))
                    completion?(token, false)
                }
                return
            }

            let state = RecordingState(token: token, resampler: streamResampler, rate: format.sampleRate)

            self.lock.lock()
            guard self.activeToken == token else {
                self.lock.unlock()
                DispatchQueue.main.async { completion?(token, false) }
                return
            }
            self.currentState = state
            self.lastNativeRate = format.sampleRate
            self.lock.unlock()

            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self, state] buffer, _ in
                guard let self else { return }
                guard let copy = Self.copyBuffer(buffer) else { return }

                self.resamplerQueue.async { [weak self, state] in
                    guard let self else { return }
                    var level: Float?
                    self.lock.lock()
                    let accepting = state.acceptingBuffers
                    self.lock.unlock()
                    if accepting {
                        level = state.resampler.append(buffer: copy)
                    }

                    if let level {
                        DispatchQueue.main.async { self.onLevel?(state.token, level) }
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
                if self.currentState === state {
                    state.acceptingBuffers = false
                    self.currentState = nil
                }
                self.lock.unlock()
                DispatchQueue.main.async { completion?(token, false) }
                return
            }

            do {
                try engine.start()
                self.lock.lock()
                let stillRecording = (self.activeToken == token)
                if stillRecording {
                    state.engine = engine
                    self._isRecording = true
                }
                self.lock.unlock()
                if !stillRecording {
                    input.removeTap(onBus: 0)
                    engine.stop()
                    state.engine = nil
                    self.lock.lock()
                    if self.currentState === state {
                        state.acceptingBuffers = false
                        self.currentState = nil
                    }
                    self.lock.unlock()
                }
                DispatchQueue.main.async { completion?(token, stillRecording) }
            } catch {
                input.removeTap(onBus: 0)
                engine.stop()
                self.clearTokenIfMatching(token)
                DispatchQueue.main.async {
                    self.onError?(token, L10n.tr("overlay.mic_error"))
                    completion?(token, false)
                }
            }
        }
        return token
    }

    func stop(completion: @escaping (Capture) -> Void) {
        lock.lock()
        let state = currentState
        let fallbackRate = lastNativeRate
        activeToken = nil
        _isRecording = false
        currentState = nil
        lock.unlock()

        guard let state else {
            let capture = Capture(samples16k: [], sourceSampleRate: fallbackRate, durationSeconds: 0, error: nil)
            DispatchQueue.main.async { completion(capture) }
            return
        }

        let fallbackRateForSession = state.rate
        audioQueue.async { [weak self] in
            guard let self else {
                let capture = Capture(samples16k: [], sourceSampleRate: fallbackRateForSession, durationSeconds: 0, error: nil)
                DispatchQueue.main.async { completion(capture) }
                return
            }
            if let engine = state.engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                state.engine = nil
            }

            // Drain any already-enqueued tap buffers belonging to this session
            // before flushing its resampler. Buffers queued after this block
            // see `acceptingBuffers == false` and are ignored.
            self.resamplerQueue.async { [weak self] in
                guard let self else {
                    let capture = Capture(samples16k: [], sourceSampleRate: fallbackRateForSession, durationSeconds: 0, error: nil)
                    DispatchQueue.main.async { completion(capture) }
                    return
                }

                self.lock.lock()
                state.acceptingBuffers = false
                self.lock.unlock()

                let activeResampler = state.resampler
                let rate = state.rate
                let duration = activeResampler.sourceRate > 0
                    ? Double(activeResampler.inputFramesProcessed) / activeResampler.sourceRate
                    : 0
                let capture: Capture
                do {
                    let samples = try activeResampler.finish()
                    capture = Capture(samples16k: samples, sourceSampleRate: rate, durationSeconds: duration, error: nil)
                } catch {
                    capture = Capture(samples16k: [], sourceSampleRate: rate, durationSeconds: duration, error: error)
                }

                DispatchQueue.main.async {
                    completion(capture)
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        let state = currentState
        activeToken = nil
        _isRecording = false
        currentState = nil
        if let state {
            state.acceptingBuffers = false
        }
        lock.unlock()

        if let resampler = state?.resampler {
            resamplerQueue.async {
                resampler.reset()
            }
        }

        audioQueue.async {
            guard let state, let engine = state.engine else { return }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            state.engine = nil
        }
    }

    private func clearTokenIfMatching(_ token: UUID) {
        lock.lock()
        var oldState: RecordingState?
        if activeToken == token {
            activeToken = nil
            _isRecording = false
            if let state = currentState, state.token == token {
                state.acceptingBuffers = false
                oldState = state
                currentState = nil
            }
        }
        lock.unlock()
        if let resampler = oldState?.resampler {
            resamplerQueue.async {
                resampler.reset()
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
