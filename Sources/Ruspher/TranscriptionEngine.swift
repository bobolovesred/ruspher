import Foundation
import TranscribeCpp

/// Wraps the transcribe.cpp model + session. One serial queue owns the session,
/// because a Session must not be used concurrently.
final class TranscriptionEngine {
    struct ModelLimits {
        var modelMaxAudioSeconds: Double
        var sessionMaxAudioSeconds: Double
        var supportsLongForm: Bool
    }

    private var model: Model?
    private var session: Session?
    private let queue = DispatchQueue(label: "dev.ruspher.asr", qos: .userInitiated)

    private(set) var isReady = false
    private(set) var limits: ModelLimits?

    // MARK: - Loading

    private func performLoad(at path: String) throws {
        try? Transcribe.initBackends()

        let options: ModelOptions
        if Transcribe.backendAvailable(.metal) {
            options = ModelOptions(backend: .metal)
        } else {
            options = ModelOptions(backend: .cpuAccel)
        }

        let model = try Model(path: path, options: options)
        let session = try model.session(SessionOptions(nThreads: 4))

        // Warm up Metal kernels so the first real dictation doesn't pay the
        // one-time shader compilation cost.
        _ = try? session.run([Float](repeating: 0, count: 8_000), options: RunOptions(timestamps: .none))

        let capabilities = try? model.capabilities
        let sessionLimits = session.limits
        let limits = ModelLimits(
            modelMaxAudioSeconds: Double(capabilities?.maxAudioMs ?? 0) / 1000,
            sessionMaxAudioSeconds: Double(sessionLimits.effectiveMaxAudioMs) / 1000,
            supportsLongForm: model.supports(.longForm)
        )
        let modelLimit = limits.modelMaxAudioSeconds > 0
            ? String(format: "%.1fs", limits.modelMaxAudioSeconds)
            : "unbounded"
        let sessionLimit = limits.sessionMaxAudioSeconds > 0
            ? String(format: "%.1fs", limits.sessionMaxAudioSeconds)
            : "unbounded"
        Log.write("model limits: model=\(modelLimit) session=\(sessionLimit) longForm=\(limits.supportsLongForm ? "yes" : "no")")

        self.model = model
        self.session = session
        self.limits = limits
        self.isReady = true
    }

    func loadModel(at path: String, completion: ((Bool) -> Void)? = nil) {
        queue.async {
            do {
                try self.performLoad(at: path)
                DispatchQueue.main.async { completion?(true) }
            } catch {
                self.isReady = false
                print("Ruspher: model load failed: \(error)")
                DispatchQueue.main.async { completion?(false) }
            }
        }
    }

    func loadModelSync(at path: String) throws {
        var thrown: Error?
        let semaphore = DispatchSemaphore(value: 0)
        queue.async {
            do {
                try self.performLoad(at: path)
            } catch {
                thrown = error
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let thrown { throw thrown }
    }

    // MARK: - Transcription

    private func performTranscribe(_ pcm: [Float]) throws -> String {
        guard let session = self.session else {
            throw NSError(
                domain: "Ruspher",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Модель ещё не загружена"]
            )
        }
        let transcript = try session.run(pcm, options: RunOptions(timestamps: .none))
        return transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribe(_ pcm: [Float], completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            let result = Result { try self.performTranscribe(pcm) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func transcribeSync(_ pcm: [Float]) throws -> String {
        var outcome: Result<String, Error>!
        let semaphore = DispatchSemaphore(value: 0)
        queue.async {
            outcome = Result { try self.performTranscribe(pcm) }
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome.get()
    }
}
