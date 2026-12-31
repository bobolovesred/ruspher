import Foundation

/// Runs a single cancellable async post-processing operation (translate, command
/// or polish), replacing any previously running one. Guarantees that exactly one
/// completion callback fires on the main thread for the current generation and
/// centralizes cancellation / NSError logging.
final class TextTransformRunner {
    /// Lock-protected mutable state shared with the task closure without
    /// capturing the runner itself (keeps strict concurrency clean).
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var generation: UInt64 = 0
        private var activeTask: Task<Void, Never>?

        var hasActiveTask: Bool {
            lock.lock()
            defer { lock.unlock() }
            return activeTask != nil
        }

        func begin() -> (token: UInt64, previous: Task<Void, Never>?) {
            lock.lock()
            generation &+= 1
            let token = generation
            let previous = activeTask
            activeTask = nil
            lock.unlock()
            return (token, previous)
        }

        func install(_ task: Task<Void, Never>, token: UInt64) {
            lock.lock()
            if generation == token {
                activeTask = task
            } else {
                lock.unlock()
                task.cancel()
                return
            }
            lock.unlock()
        }

        /// Returns true if `token` is still the current generation, and marks
        /// it finished so stale completions are rejected afterwards.
        func finish(token: UInt64) -> Bool {
            lock.lock()
            guard generation == token else {
                lock.unlock()
                return false
            }
            generation &+= 1
            activeTask = nil
            lock.unlock()
            return true
        }

        @discardableResult
        func cancel() -> Task<Void, Never>? {
            lock.lock()
            generation &+= 1
            let task = activeTask
            activeTask = nil
            lock.unlock()
            task?.cancel()
            return task
        }
    }

    private let state = State()

    var hasActiveTask: Bool { state.hasActiveTask }

    deinit {
        state.cancel()
    }

    func cancel() {
        state.cancel()
    }

    /// Starts `operation`, cancelling any previous one. Callbacks are invoked on
    /// the main thread only if this run is still the current generation.
    func run(
        logPrefix: String,
        operation: @escaping () async throws -> String,
        onSuccess: @escaping (String) -> Void,
        onCancellation: @escaping () -> Void = {},
        onFailure: @escaping (Error) -> Void
    ) {
        let sharedState = self.state
        let (token, previous) = sharedState.begin()
        previous?.cancel()

        let task = Task {
            do {
                try Task.checkCancellation()
                let result = try await operation()
                try Task.checkCancellation()
                await MainActor.run {
                    guard sharedState.finish(token: token) else { return }
                    onSuccess(result)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard sharedState.finish(token: token) else { return }
                    onCancellation()
                }
            } catch {
                let nsError = error as NSError
                Log.write("\(logPrefix) failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    guard sharedState.finish(token: token) else { return }
                    onFailure(error)
                }
            }
        }
        sharedState.install(task, token: token)
    }
}
