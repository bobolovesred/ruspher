import Foundation

/// Persists the most recent captured 16 kHz mono Float32 clip to disk while
/// transcription/translation is in flight so a crash or forced quit never loses a dictation.
final class CrashRecoveryStore {
    struct Metadata: Codable, Equatable {
        let duration: TimeInterval
        let appName: String
        let createdAt: Date
        let sampleCount: Int
    }

    struct RecoveredClip {
        let samples16k: [Float]
        let metadata: Metadata
    }

    private let directory: URL
    private let pcmURL: URL
    private let metaURL: URL
    private let queue = DispatchQueue(label: "dev.ruspher.recovery", qos: .utility)
    private let queueKey = DispatchSpecificKey<Bool>()

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = appSupport.appendingPathComponent("Ruspher/recovery", isDirectory: true)
        }
        self.pcmURL = self.directory.appendingPathComponent("pending.f32")
        self.metaURL = self.directory.appendingPathComponent("pending.json")
        queue.setSpecific(key: queueKey, value: true)
    }

    var hasPendingClip: Bool {
        runSync { pendingPairExists() }
    }

    func save(samples16k: [Float], duration: TimeInterval, appName: String) {
        guard !samples16k.isEmpty else { return }
        let meta = Metadata(
            duration: duration,
            appName: appName,
            createdAt: Date(),
            sampleCount: samples16k.count
        )
        queue.async { [self] in
            saveLocked(samples16k: samples16k, meta: meta)
        }
    }

    func loadPending() -> RecoveredClip? {
        runSync { loadPendingLocked() }
    }

    /// Async variant so the coordinator doesn't read a multi-megabyte clip on
    /// the main thread. Completion is delivered on the main queue.
    func loadPending(completion: @escaping (RecoveredClip?) -> Void) {
        queue.async { [self] in
            let clip = loadPendingLocked()
            DispatchQueue.main.async {
                completion(clip)
            }
        }
    }

    func clear() {
        queue.async { [self] in
            removePendingPairLocked()
        }
    }

    func flush() {
        if DispatchQueue.getSpecific(key: queueKey) == true { return }
        queue.sync {}
    }

    // MARK: - Queue-confined helpers

    private func runSync<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            return body()
        }
        return queue.sync(execute: body)
    }

    private func pendingPairExists() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: pcmURL.path) && fm.fileExists(atPath: metaURL.path)
    }

    private func removePendingPairLocked() {
        let fm = FileManager.default
        if fm.fileExists(atPath: pcmURL.path) {
            do { try fm.removeItem(at: pcmURL) } catch {
                Log.write("recovery: failed to remove clip: \(error.localizedDescription)")
            }
        }
        if fm.fileExists(atPath: metaURL.path) {
            do { try fm.removeItem(at: metaURL) } catch {
                Log.write("recovery: failed to remove metadata: \(error.localizedDescription)")
            }
        }
    }

    private func saveLocked(samples16k: [Float], meta: Metadata) {
        let fm = FileManager.default
        let stamp = UUID().uuidString
        let stagedPCM = directory.appendingPathComponent(".pending-\(stamp).f32")
        let stagedMeta = directory.appendingPathComponent(".pending-\(stamp).json")
        defer {
            try? fm.removeItem(at: stagedPCM)
            try? fm.removeItem(at: stagedMeta)
        }

        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let pcmData = samples16k.withUnsafeBufferPointer { Data(buffer: $0) }
            let metaData = try JSONEncoder().encode(meta)
            try pcmData.write(to: stagedPCM, options: .atomic)
            try metaData.write(to: stagedMeta, options: .atomic)

            // Both staged files are complete before touching the live pair. If
            // committing either half fails, remove both so no mismatched pair
            // can be observed by a later launch.
            do {
                try? fm.removeItem(at: pcmURL)
                try? fm.removeItem(at: metaURL)
                try fm.moveItem(at: stagedPCM, to: pcmURL)
                do {
                    try fm.moveItem(at: stagedMeta, to: metaURL)
                } catch {
                    try? fm.removeItem(at: pcmURL)
                    throw error
                }
            } catch {
                try? fm.removeItem(at: pcmURL)
                try? fm.removeItem(at: metaURL)
                throw error
            }
        } catch {
            Log.write("recovery: save failed: \(error.localizedDescription)")
        }
    }

    private func loadPendingLocked() -> RecoveredClip? {
        guard pendingPairExists() else { return nil }
        let metaData: Data
        let meta: Metadata
        let pcmData: Data
        do {
            metaData = try Data(contentsOf: metaURL)
            meta = try JSONDecoder().decode(Metadata.self, from: metaData)
            pcmData = try Data(contentsOf: pcmURL)
        } catch {
            Log.write("recovery: load failed: \(error.localizedDescription)")
            removePendingPairLocked()
            return nil
        }

        let stride = MemoryLayout<Float>.size
        guard meta.sampleCount > 0,
              pcmData.count % stride == 0,
              pcmData.count == meta.sampleCount * stride else {
            Log.write("recovery: discarding inconsistent clip sampleCount=\(meta.sampleCount) bytes=\(pcmData.count)")
            removePendingPairLocked()
            return nil
        }

        let count = pcmData.count / stride
        let samples = pcmData.withUnsafeBytes { raw -> [Float] in
            let ptr = raw.bindMemory(to: Float.self)
            return Array(ptr.prefix(count))
        }
        guard !samples.isEmpty else {
            removePendingPairLocked()
            return nil
        }
        return RecoveredClip(samples16k: samples, metadata: meta)
    }
}
