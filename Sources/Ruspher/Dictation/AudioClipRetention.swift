import Foundation

/// Retains the most recent recorded audio clip for a short TTL so it can be
/// re-transcribed with another model. Cleared on expiry or memory pressure.
///
/// All state is guarded by `lock`, so `retain`/`clear`/`hasCapture`/`capture`
/// are safe to call from any thread or queue. Expiry work items carry a
/// generation token so a stale timer can never clear a newer capture.
final class AudioClipRetention {
    static let defaultRetentionSeconds: TimeInterval = 15 * 60

    private let retentionSeconds: TimeInterval
    private let workQueue: DispatchQueue
    private let lock = NSLock()

    private var expiryWork: DispatchWorkItem?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var generation: UInt64 = 0
    private var _capture: LastAudioCapture?
    private var _onClear: (() -> Void)?

    /// Currently retained capture (thread-safe snapshot).
    var capture: LastAudioCapture? {
        lock.lock()
        defer { lock.unlock() }
        return _capture
    }

    /// Called when a retained clip is cleared (expiry, memory pressure or manual).
    var onClear: (() -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onClear
        }
        set {
            lock.lock()
            _onClear = newValue
            lock.unlock()
        }
    }

    var hasCapture: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _capture != nil
    }

    init(retentionSeconds: TimeInterval = AudioClipRetention.defaultRetentionSeconds,
         workQueue: DispatchQueue = .main) {
        self.retentionSeconds = retentionSeconds
        self.workQueue = workQueue
    }

    deinit {
        lock.lock()
        expiryWork?.cancel()
        expiryWork = nil
        let source = memoryPressureSource
        memoryPressureSource = nil
        lock.unlock()
        source?.cancel()
    }

    func retain(_ capture: LastAudioCapture, after seconds: TimeInterval? = nil) {
        let rawDelay = seconds ?? retentionSeconds
        let delay = rawDelay.isFinite ? max(0, rawDelay) : 0

        lock.lock()
        generation &+= 1
        let token = generation
        _capture = capture
        expiryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.expireIfCurrent(token: token)
        }
        expiryWork = work
        lock.unlock()

        workQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func clear() {
        clearIfCurrent(token: nil)
    }

    func installMemoryPressureHandler() {
        lock.lock()
        guard memoryPressureSource == nil else {
            lock.unlock()
            return
        }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: workQueue
        )
        source.setEventHandler { [weak self] in
            self?.clear()
            Log.write("memory pressure: cleared cached audio clip")
        }
        source.resume()
        memoryPressureSource = source
        lock.unlock()
    }

    private func expireIfCurrent(token: UInt64) {
        clearIfCurrent(token: token)
    }

    private func clearIfCurrent(token: UInt64?) {
        lock.lock()
        if let token, generation != token {
            lock.unlock()
            return
        }
        generation &+= 1
        expiryWork?.cancel()
        expiryWork = nil
        let hadCapture = _capture != nil
        if hadCapture {
            _capture = nil
        }
        let callback = hadCapture ? _onClear : nil
        lock.unlock()
        callback?()
    }
}
