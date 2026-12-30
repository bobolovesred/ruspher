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

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = appSupport.appendingPathComponent("Ruspher/recovery", isDirectory: true)
        }
        self.pcmURL = self.directory.appendingPathComponent("pending.f32")
        self.metaURL = self.directory.appendingPathComponent("pending.json")
    }

    var hasPendingClip: Bool {
        FileManager.default.fileExists(atPath: pcmURL.path) &&
            FileManager.default.fileExists(atPath: metaURL.path)
    }

    func save(samples16k: [Float], duration: TimeInterval, appName: String) {
        guard !samples16k.isEmpty else { return }
        let meta = Metadata(
            duration: duration,
            appName: appName,
            createdAt: Date(),
            sampleCount: samples16k.count
        )
        let dir = directory
        let pcmTarget = pcmURL
        let metaTarget = metaURL
        queue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = samples16k.withUnsafeBufferPointer { Data(buffer: $0) }
            try? data.write(to: pcmTarget, options: .atomic)
            if let metaData = try? JSONEncoder().encode(meta) {
                try? metaData.write(to: metaTarget, options: .atomic)
            }
        }
    }

    func loadPending() -> RecoveredClip? {
        queue.sync {
            guard let metaData = try? Data(contentsOf: metaURL),
                  let meta = try? JSONDecoder().decode(Metadata.self, from: metaData),
                  let pcmData = try? Data(contentsOf: pcmURL),
                  pcmData.count >= MemoryLayout<Float>.size,
                  pcmData.count % MemoryLayout<Float>.size == 0 else {
                return nil
            }
            let count = pcmData.count / MemoryLayout<Float>.size
            let samples = pcmData.withUnsafeBytes { raw -> [Float] in
                let ptr = raw.bindMemory(to: Float.self)
                return Array(ptr.prefix(count))
            }
            guard !samples.isEmpty else { return nil }
            return RecoveredClip(samples16k: samples, metadata: meta)
        }
    }

    func clear() {
        let pcmTarget = pcmURL
        let metaTarget = metaURL
        queue.async {
            try? FileManager.default.removeItem(at: pcmTarget)
            try? FileManager.default.removeItem(at: metaTarget)
        }
    }

    func flush() {
        queue.sync {}
    }
}
