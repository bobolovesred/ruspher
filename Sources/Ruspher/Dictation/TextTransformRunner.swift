import Foundation

/// Runs a single cancellable async post-processing operation (translate, command
/// or polish), replacing any previously running one. Guarantees that exactly one
/// completion callback fires on the main thread for the current generation and
/// centralizes cancellation / NSError logging.
final class TextTransformRunner {
    private var activeTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    var hasActiveTask: Bool { activeTask != nil }

    func cancel() {
        generation &+= 1
        activeTask?.cancel()
        activeTask = nil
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
        generation &+= 1
        let token = generation
        activeTask?.cancel()

        activeTask = Task { [weak self] in
            do {
                let result = try await operation()
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.activeTask = nil
                    onSuccess(result)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.activeTask = nil
                    onCancellation()
                }
            } catch {
                let nsError = error as NSError
                Log.write("\(logPrefix) failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.activeTask = nil
                    onFailure(error)
                }
            }
        }
    }
}
