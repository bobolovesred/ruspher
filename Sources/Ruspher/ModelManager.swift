import Foundation

/// Downloads the GigaAM-v4 GGUF into Application Support on first run.
final class ModelManager: NSObject, URLSessionDownloadDelegate {
    static let shared = ModelManager()

    static let modelFileName = "gigaam-v4-e2e-rnnt-Q8_0.gguf"
    static let remoteURL = URL(string:
        "https://huggingface.co/handy-computer/gigaam-v4-e2e-rnnt-gguf/resolve/main/gigaam-v4-e2e-rnnt-Q8_0.gguf"
    )!

    var onProgress: ((Double) -> Void)?
    var onFinish: ((Result<URL, Error>) -> Void)?

    private var session: URLSession!
    private var task: URLSessionDownloadTask?
    private(set) var isDownloading = false

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Ruspher/models", isDirectory: true)
    }

    var modelURL: URL {
        modelsDirectory.appendingPathComponent(Self.modelFileName)
    }

    var isModelPresent: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: modelURL.path),
              let size = attributes[.size] as? Int64 else {
            return false
        }
        return size > 100_000_000
    }

    func download() {
        guard !isDownloading else { return }
        isDownloading = true

        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        let task = session.downloadTask(with: Self.remoteURL)
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        task = nil
        isDownloading = false
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.onProgress?(progress) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let destination = modelURL
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            isDownloading = false
            DispatchQueue.main.async {
                self.onProgress?(1.0)
                self.onFinish?(.success(destination))
            }
        } catch {
            isDownloading = false
            DispatchQueue.main.async { self.onFinish?(.failure(error)) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        isDownloading = false
        DispatchQueue.main.async { self.onFinish?(.failure(error)) }
    }
}
