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
    /// Token of the active AudioRecorder session; late callbacks with another
    /// token are ignored by the coordinator.
    var recordingToken: UUID?
}

/// Token and ownership flags for one in-flight dictation action. Late async
/// callbacks compare their captured context against the coordinator's current
/// operation so stale work can never mutate state or UI of a newer action.
final class OperationContext {
    enum Kind: Equatable {
        case dictation
        case translation
        case command
        case polish
        case translateLast
        case recovery
        case retranscribe
        case fileTranscription
    }

    let id: UUID
    let kind: Kind
    /// True only when this operation wrote the crash-recovery clip (live
    /// dictation / recovery) and is therefore allowed to clear it.
    var ownsRecovery: Bool
    /// True only when this exact operation hit the recording duration limit.
    var hitRecordingLimit: Bool
    var isPendingModelLoad = false
    var isInsertionInFlight = false
    var asrCancelFlag: CancellationFlag?
    var fileCancelFlag: CancellationFlag?

    init(kind: Kind, ownsRecovery: Bool = false, id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        self.ownsRecovery = ownsRecovery
        self.hitRecordingLimit = false
    }
}
