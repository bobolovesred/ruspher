import Foundation

/// Retains the most recent recorded audio clip for a short TTL so it can be
/// re-transcribed with another model. Cleared on expiry or memory pressure.
final class AudioClipRetention {
    static let defaultRetentionSeconds: TimeInterval = 15 * 60

    private let retentionSeconds: TimeInterval
    private let workQueue: DispatchQueue
    private var expiryWork: DispatchWorkItem?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private(set) var capture: LastAudioCapture?

    /// Called when a retained clip is cleared (expiry, memory pressure or manual).
    var onClear: (() -> Void)?

    var hasCapture: Bool { capture != nil }

    init(retentionSeconds: TimeInterval = AudioClipRetention.defaultRetentionSeconds,
         workQueue: DispatchQueue = .main) {
        self.retentionSeconds = retentionSeconds
        self.workQueue = workQueue
    }

    deinit {
        expiryWork?.cancel()
        memoryPressureSource?.cancel()
    }

    func retain(_ capture: LastAudioCapture, after seconds: TimeInterval? = nil) {
        self.capture = capture
        expiryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clear()
        }
        expiryWork = work
        workQueue.asyncAfter(deadline: .now() + (seconds ?? retentionSeconds), execute: work)
    }

    func clear() {
        expiryWork?.cancel()
        expiryWork = nil
        guard capture != nil else { return }
        capture = nil
        onClear?()
    }

    func installMemoryPressureHandler() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            self?.clear()
            Log.write("memory pressure: cleared cached audio clip")
        }
        source.resume()
        memoryPressureSource = source
    }
}
