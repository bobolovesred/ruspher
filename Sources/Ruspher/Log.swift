import Foundation

/// Append-only rotating log at ~/Library/Logs/Ruspher.log.
enum Log {
    static let maxBytes: UInt64 = 2 * 1024 * 1024

    static let fileURL: URL = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let logs = library.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("Ruspher.log")
    }()

    private static let backupURL: URL = fileURL.deletingLastPathComponent().appendingPathComponent("Ruspher.log.old")

    private static let queue = DispatchQueue(label: "dev.ruspher.log")
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func write(_ message: String) {
        queue.async {
            rotateIfNeeded()
            let line = "\(formatter.string(from: Date())) \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private static func rotateIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? UInt64,
              size >= maxBytes else {
            return
        }
        try? FileManager.default.removeItem(at: backupURL)
        try? FileManager.default.moveItem(at: fileURL, to: backupURL)
    }

    /// Drain pending writes before `_exit()` skips normal process teardown.
    static func flush() {
        queue.sync {}
    }
}
