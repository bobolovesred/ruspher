import CryptoKit
import Foundation

struct ModelPreset: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var subtitle: String
    var sizeLabel: String
    var fileName: String
    var remoteURLString: String?
    var sha256: String? = nil
    var isCustom: Bool = false

    var remoteURL: URL? {
        guard let remoteURLString else { return nil }
        return URL(string: remoteURLString)
    }

    var localizedSubtitle: String {
        switch id {
        case "gigaam-v4": return L10n.tr("model.subtitle.gigaam")
        case "parakeet-tdt-v3": return L10n.tr("model.subtitle.parakeet")
        case "whisper-large-v3-turbo": return L10n.tr("model.subtitle.whisper_turbo")
        case "whisper-small": return L10n.tr("model.subtitle.whisper_small")
        case "qwen3-asr-0.6b": return L10n.tr("model.subtitle.qwen")
        default:
            if subtitle == "Своя ссылка" { return L10n.tr("model.subtitle.custom_url") }
            if subtitle == "Локальный файл" { return L10n.tr("model.subtitle.local_file") }
            return subtitle
        }
    }

    var localizedSizeLabel: String {
        if sizeLabel.hasSuffix(" МБ") {
            let number = String(sizeLabel.dropLast(3))
            return L10n.tr("model.size.mb_label", number)
        }
        if sizeLabel == "Локальная" {
            return L10n.tr("model.size.local")
        }
        return sizeLabel
    }

    /// Signature Metal orb accent color for this model during recording.
    var accentHex: UInt32 {
        switch id {
        case "gigaam-v4": return 0x9675FF
        case "parakeet-tdt-v3": return 0x2AD4A8
        case "whisper-large-v3-turbo": return 0xFF9F43
        case "whisper-small": return 0xFF7A90
        case "qwen3-asr-0.6b": return 0x4DA3FF
        default: return 0xA88BFF
        }
    }

    static let builtIn: [ModelPreset] = [
        ModelPreset(
            id: "gigaam-v4",
            name: "GigaAM-v4",
            subtitle: "Русский · Sber · пунктуация и регистр",
            sizeLabel: "243 МБ",
            fileName: "gigaam-v4-e2e-rnnt-Q8_0.gguf",
            remoteURLString: "https://huggingface.co/handy-computer/gigaam-v4-e2e-rnnt-gguf/resolve/main/gigaam-v4-e2e-rnnt-Q8_0.gguf",
            sha256: "debd6179b9948beba5c60c0944285e577f732610dd50dee1233884e4b46e3e29"
        ),
        ModelPreset(
            id: "parakeet-tdt-v3",
            name: "Parakeet TDT v3",
            subtitle: "RU + EN + 25 языков · NVIDIA · быстрая",
            sizeLabel: "705 МБ",
            fileName: "parakeet-tdt-0.6b-v3-Q8_0.gguf",
            remoteURLString: "https://huggingface.co/handy-computer/parakeet-tdt-0.6b-v3-gguf/resolve/main/parakeet-tdt-0.6b-v3-Q8_0.gguf"
        ),
        ModelPreset(
            id: "whisper-large-v3-turbo",
            name: "Whisper Large v3 Turbo",
            subtitle: "99 языков · OpenAI · высокая точность",
            sizeLabel: "591 МБ",
            fileName: "whisper-large-v3-turbo-Q5_K_M.gguf",
            remoteURLString: "https://huggingface.co/handy-computer/whisper-large-v3-turbo-gguf/resolve/main/whisper-large-v3-turbo-Q5_K_M.gguf"
        ),
        ModelPreset(
            id: "whisper-small",
            name: "Whisper Small",
            subtitle: "99 языков · OpenAI · компактная",
            sizeLabel: "257 МБ",
            fileName: "whisper-small-Q8_0.gguf",
            remoteURLString: "https://huggingface.co/handy-computer/whisper-small-gguf/resolve/main/whisper-small-Q8_0.gguf"
        ),
        ModelPreset(
            id: "qwen3-asr-0.6b",
            name: "Qwen3-ASR 0.6B",
            subtitle: "Мультиязычная · Alibaba · Q8_0",
            sizeLabel: "811 МБ",
            fileName: "Qwen3-ASR-0.6B-Q8_0.gguf",
            remoteURLString: "https://huggingface.co/handy-computer/Qwen3-ASR-0.6B-gguf/resolve/main/Qwen3-ASR-0.6B-Q8_0.gguf"
        )
    ]
}

enum ModelManagerError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case fileTooSmall
    case invalidFormat(String)
    case checksumMismatch
    case missingRemoteURL

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.tr("model.error.invalid_url")
        case .httpStatus(let code):
            return L10n.tr("model.error.http_status", code)
        case .fileTooSmall:
            return L10n.tr("model.error.file_too_small")
        case .invalidFormat(let expected):
            return L10n.tr("model.error.invalid_format", expected)
        case .checksumMismatch:
            return L10n.tr("model.error.checksum_mismatch")
        case .missingRemoteURL:
            return L10n.tr("model.error.missing_url")
        }
    }
}

/// Manages built-in and custom GGUF/bin ASR models in Application Support.
final class ModelManager: NSObject, URLSessionDownloadDelegate {
    static let shared = ModelManager()

    private enum Keys {
        static let activeModelID = "activeModelID"
        static let customModels = "customModels"
    }

    var onProgress: ((String, Double) -> Void)?
    var onFinish: ((String, Result<URL, Error>) -> Void)?

    private let defaults: UserDefaults
    private var session: URLSession!
    private var task: URLSessionDownloadTask?
    private let stateLock = NSLock()
    private var _downloadingModelID: String?

    var downloadingModelID: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _downloadingModelID
    }

    var isDownloading: Bool {
        downloadingModelID != nil
    }

    private var _customModels: [ModelPreset] = []
    private var _activeModelID: String = ModelPreset.builtIn[0].id

    var customModels: [ModelPreset] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _customModels
    }

    var activeModelID: String {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _activeModelID
        }
        set {
            stateLock.lock()
            _activeModelID = newValue
            stateLock.unlock()
            defaults.set(newValue, forKey: Keys.activeModelID)
        }
    }

    var allModels: [ModelPreset] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ModelPreset.builtIn + _customModels
    }

    var activeModel: ModelPreset {
        stateLock.lock()
        let models = ModelPreset.builtIn + _customModels
        let id = _activeModelID
        stateLock.unlock()
        return models.first(where: { $0.id == id }) ?? ModelPreset.builtIn[0]
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.customModels),
           let decoded = try? JSONDecoder().decode([ModelPreset].self, from: data) {
            self._customModels = decoded
        }

        let storedID = defaults.string(forKey: Keys.activeModelID) ?? ModelPreset.builtIn[0].id
        let knownIDs = Set((ModelPreset.builtIn + _customModels).map(\.id))
        self._activeModelID = knownIDs.contains(storedID) ? storedID : ModelPreset.builtIn[0].id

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
        url(for: activeModel)
    }

    var isModelPresent: Bool {
        isPresent(activeModel)
    }

    func url(for model: ModelPreset) -> URL {
        modelsDirectory.appendingPathComponent(model.fileName)
    }

    func isPresent(_ model: ModelPreset) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: model).path),
              let size = attributes[.size] as? Int64 else {
            return false
        }
        return size > 5_000_000
    }

    func downloadedFileSizeLabel(for model: ModelPreset) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: model).path),
              let size = attributes[.size] as? Int64,
              size > 5_000_000 else {
            return nil
        }
        let mb = Double(size) / (1024 * 1024)
        return L10n.tr("model.size.mb", mb)
    }

    // MARK: - Download

    func download(model: ModelPreset? = nil) {
        let target = model ?? activeModel
        guard let remoteURL = target.remoteURL else {
            DispatchQueue.main.async {
                self.onFinish?(target.id, .failure(ModelManagerError.missingRemoteURL))
            }
            return
        }

        stateLock.lock()
        guard _downloadingModelID == nil else {
            stateLock.unlock()
            return
        }
        _downloadingModelID = target.id
        stateLock.unlock()

        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        let downloadTask = session.downloadTask(with: remoteURL)
        downloadTask.taskDescription = target.id
        stateLock.lock()
        self.task = downloadTask
        stateLock.unlock()
        downloadTask.resume()
    }

    func cancel() {
        stateLock.lock()
        let activeTask = task
        task = nil
        _downloadingModelID = nil
        stateLock.unlock()
        activeTask?.cancel()
    }

    // MARK: - Custom models & management

    @discardableResult
    func addCustomModel(name: String, urlString: String) throws -> ModelPreset {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host, !host.isEmpty else {
            throw ModelManagerError.invalidURL
        }

        if let existing = allModels.first(where: { $0.remoteURLString == trimmedURL }) {
            return existing
        }

        let id = "custom-\(UUID().uuidString.prefix(8))"
        let rawFileName = url.lastPathComponent
        let baseFileName: String
        if rawFileName.isEmpty || rawFileName == "/" || rawFileName == "." || rawFileName == ".." {
            baseFileName = "\(id).gguf"
        } else {
            baseFileName = rawFileName
        }

        let collides = allModels.contains(where: { $0.fileName == baseFileName })
        let fileName = collides ? "\(id)-\(baseFileName)" : baseFileName

        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = cleanedName.isEmpty
            ? baseFileName.replacingOccurrences(of: ".gguf", with: "").replacingOccurrences(of: ".bin", with: "")
            : cleanedName

        let preset = ModelPreset(
            id: id,
            name: displayName,
            subtitle: host,
            sizeLabel: "URL",
            fileName: fileName,
            remoteURLString: trimmedURL,
            isCustom: true
        )
        appendCustomModel(preset)
        return preset
    }

    static func verifyModelFile(
        at url: URL,
        fileName: String,
        expectedSHA256: String? = nil,
        minBytes: Int64 = 5_000_000
    ) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs[.size] as? Int64) ?? 0
        guard bytes > minBytes else {
            throw ModelManagerError.fileTooSmall
        }

        if fileName.lowercased().hasSuffix(".gguf") {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 4) ?? Data()
            guard header == Data("GGUF".utf8) else {
                throw ModelManagerError.invalidFormat("GGUF")
            }
        }

        if let expected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !expected.isEmpty {
            let actual = try sha256Hex(of: url)
            guard actual == expected else {
                throw ModelManagerError.checksumMismatch
            }
        }
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func importLocalModel(from sourceURL: URL) throws -> ModelPreset {
        let fileName = sourceURL.lastPathComponent
        try Self.verifyModelFile(at: sourceURL, fileName: fileName, minBytes: 0)

        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let destination = modelsDirectory.appendingPathComponent(fileName)

        if sourceURL.standardizedFileURL != destination.standardizedFileURL {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: sourceURL, to: destination)
        }

        if let existing = allModels.first(where: { $0.fileName == fileName }) {
            return existing
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let bytes = (attrs?[.size] as? Int64) ?? 0
        let sizeLabel = bytes > 0 ? L10n.tr("model.size.mb", Double(bytes) / (1024 * 1024)) : L10n.tr("model.size.local")

        let displayName = sourceURL.deletingPathExtension().lastPathComponent
        let preset = ModelPreset(
            id: "local-\(UUID().uuidString.prefix(8))",
            name: displayName,
            subtitle: "Локальный файл",
            sizeLabel: sizeLabel,
            fileName: fileName,
            remoteURLString: nil,
            isCustom: true
        )
        appendCustomModel(preset)
        return preset
    }

    func delete(_ model: ModelPreset) {
        let fileURL = url(for: model)
        try? FileManager.default.removeItem(at: fileURL)
        if model.isCustom {
            stateLock.lock()
            _customModels.removeAll { $0.id == model.id }
            let snapshot = _customModels
            let shouldResetActive = (_activeModelID == model.id)
            if shouldResetActive {
                _activeModelID = ModelPreset.builtIn[0].id
            }
            stateLock.unlock()
            persistCustomModels(snapshot)
            if shouldResetActive {
                defaults.set(ModelPreset.builtIn[0].id, forKey: Keys.activeModelID)
            }
        }
    }

    private func appendCustomModel(_ preset: ModelPreset) {
        stateLock.lock()
        _customModels.append(preset)
        let snapshot = _customModels
        stateLock.unlock()
        persistCustomModels(snapshot)
    }

    private func persistCustomModels(_ models: [ModelPreset]) {
        if let data = try? JSONEncoder().encode(models) {
            defaults.set(data, forKey: Keys.customModels)
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0,
              let modelID = downloadTask.taskDescription else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.onProgress?(modelID, progress) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let modelID = downloadTask.taskDescription ?? activeModelID
        guard let target = allModels.first(where: { $0.id == modelID }) else {
            finishDownload(modelID: modelID, result: .failure(ModelManagerError.invalidURL))
            return
        }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finishDownload(modelID: modelID, result: .failure(ModelManagerError.httpStatus(http.statusCode)))
            return
        }

        do {
            try Self.verifyModelFile(at: location, fileName: target.fileName, expectedSHA256: target.sha256)
        } catch {
            finishDownload(modelID: modelID, result: .failure(error))
            return
        }

        let destination = url(for: target)
        do {
            try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finishDownload(modelID: modelID, result: .success(destination))
        } catch {
            finishDownload(modelID: modelID, result: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let modelID = task.taskDescription ?? activeModelID
        finishDownload(modelID: modelID, result: .failure(error))
    }

    private func finishDownload(modelID: String, result: Result<URL, Error>) {
        stateLock.lock()
        task = nil
        _downloadingModelID = nil
        stateLock.unlock()

        DispatchQueue.main.async {
            if case .success = result {
                self.onProgress?(modelID, 1.0)
            }
            self.onFinish?(modelID, result)
        }
    }
}
