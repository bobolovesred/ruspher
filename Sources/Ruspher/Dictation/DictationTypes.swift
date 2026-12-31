import Foundation

/// Thread-safe cancellation flag shared with background audio/ASR work.
final class CancellationFlag {
    private let lock = NSLock()
    private var _isCancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled
    }

    func cancel() {
        lock.lock()
        _isCancelled = true
        lock.unlock()
    }
}

/// Short-lived cache entry for the last captured audio clip.
struct LastAudioCapture {
    let samples16k: [Float]
    let duration: TimeInterval
    let appName: String
}

/// Per-recording mutable state (mode flags, target app, voice/limit tracking).
struct RecordingSession {
    let startedAt: Date
    let appName: String
    let bundleID: String?
    var translateMode: Bool
    var commandMode: Bool
    var selectedText: String?
    var heardVoice = false
    var hitRecordingLimit = false
}
