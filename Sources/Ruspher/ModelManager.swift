import CryptoKit
import CTinyASR
import Foundation

struct ModelRemoteFile: Codable, Equatable {
    /// Local file name after the download (and optional gzip decompression).
    var fileName: String
    var remoteURLString: String
    var isGzip: Bool = false
    var sha256: String? = nil
    var minBytes: Int64 = 5_000_000

    var remoteURL: URL? {
        URL(string: remoteURLString)
    }
}

struct ModelPreset: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var subtitle: String
    var sizeLabel: String
    var fileName: String
    var remoteURLString: String?
    var sha256: String? = nil
    var isCustom: Bool = false
    /// Optional multi-file bundle (e.g. TinyASR ASR + VAD + paragraph + LID models).
    var files: [ModelRemoteFile]? = nil

    var remoteURL: URL? {
        guard let remoteURLString else { return nil }
        return URL(string: remoteURLString)
    }

    var downloadFiles: [ModelRemoteFile] {
        if let files, !files.isEmpty {
            return files
        }
        guard let remoteURLString else { return [] }
        return [
            ModelRemoteFile(
                fileName: fileName,
                remoteURLString: remoteURLString,
                isGzip: false,
                sha256: sha256,
                minBytes: 5_000_000
            )
        ]
    }

    var localizedSubtitle: String {
        switch id {
        case "gigaam-v4": return L10n.tr("model.subtitle.gigaam")
        case "tinyasr-en-ru-uk": return L10n.tr("model.subtitle.tinyasr")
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
        case "tinyasr-en-ru-uk": return 0x19C3FF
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
            id: "tinyasr-en-ru-uk",
            name: "TinyASR RU · EN · UK",
            subtitle: "Русский + EN/UK · Telegram · компактная",
            sizeLabel: "40 МБ",
            fileName: "en-ru-uk.tzf",
            remoteURLString: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz",
            files: [
                ModelRemoteFile(
                    fileName: "en-ru-uk.tzf",
                    remoteURLString: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz",
                    isGzip: true,
                    sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",
                    minBytes: 30_000_000
                ),
                ModelRemoteFile(
                    fileName: "silero_vad.onnx",
                    remoteURLString: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/silero_vad.onnx.gz",
                    isGzip: true,
                    sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    minBytes: 1_000_000
                ),
                ModelRemoteFile(
                    fileName: "tinypar.tpar",
                    remoteURLString: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/tinypar.tpar.gz",
                    isGzip: true,
                    sha256: "cc84c450dd4e4fd84932e09f1e4154cced22ce2026a2e949d26ceeca072a4d50",
                    minBytes: 500_000
                ),
                ModelRemoteFile(
                    fileName: "tinylid.bin",
                    remoteURLString: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/tinylid.bin.gz",
                    isGzip: true,
                    sha256: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    minBytes: 3_000_000
                )
            ]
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
            remoteURLString: "https://huggingface.co/handy-computer/whisper-large-v3-turbo-gguf/resolve/main/whisper-large-v3-turbo-Q5_K_M.gguf",
            sha256: "06fc9923c09fb3ae878ea12c34d1be3ed18fad039ab14b4b045c7b6c40af56b2"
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

    static let defaultMinBytes: Int64 = 5_000_000
    static let localImportMinBytes: Int64 = 1_024

    private enum Keys {
        static let activeModelID = "activeModelID"
        static let customModels = "customModels"
    }

    var onProgress: ((String, Double) -> Void)?
    var onFinish: ((String, Result<URL, Error>) -> Void)?

    private let defaults: UserDefaults
    private let customModelsDirectory: URL?
    private var session: URLSession!
    private var task: URLSessionDownloadTask?
    private let stateLock = NSLock()
    private var _downloadingModelID: String?
    private var currentTaskID: Int?
    private var resumeDataByModelID: [String: Data] = [:]
    private var downloadPlan: [ModelRemoteFile] = []
    private var downloadPlanIndex = 0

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
            persistActiveModelLocked(newValue)
            stateLock.unlock()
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

    init(defaults: UserDefaults = .standard, modelsDirectory: URL? = nil) {
        self.defaults = defaults
        self.customModelsDirectory = modelsDirectory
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
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
    }

    var modelsDirectory: URL {
        if let customModelsDirectory {
            return customModelsDirectory
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Ruspher/models", isDirectory: true)
    }

    // MARK: - File name / path safety

    /// A single, non-empty, non-hidden path component without separators or
    /// parent-directory markers.
    static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("..") else {
            return false
        }
        return !name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// Extracts a safe basename from a raw (possibly percent-encoded) URL
    /// component. Path separators are decoded first, then only the final
    /// component is kept; unsafe results fall back to `fallback`.
    static func sanitizedFileName(from raw: String, fallback: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let components = decoded.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if let last = components.last.map(String.init) {
            let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
            if isSafeFileName(trimmed) {
                return trimmed
            }
        }
        let safeFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return isSafeFileName(safeFallback) ? safeFallback : "model.bin"
    }

    static func isPathInside(_ candidate: URL, root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let candidatePath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        let normalizedRoot = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath.hasPrefix(normalizedRoot) && candidatePath.count > normalizedRoot.count
    }

    static func resolvedFileURL(fileName: String, in directory: URL) -> URL? {
        guard isSafeFileName(fileName) else { return nil }
        let candidate = directory.appendingPathComponent(fileName, isDirectory: false)
        guard isPathInside(candidate, root: directory) else { return nil }
        return candidate
    }

    func resolvedFileURL(for fileName: String) -> URL? {
        Self.resolvedFileURL(fileName: fileName, in: modelsDirectory)
    }

    func minimumBytes(for model: ModelPreset) -> Int64 {
        // Locally imported models are stored without a remote URL and may be
        // small files; remote/built-in models keep the larger threshold.
        if model.isCustom && model.remoteURLString == nil {
            return Self.localImportMinBytes
        }
        return Self.defaultMinBytes
    }

    var modelURL: URL {
        url(for: activeModel)
    }

    var isModelPresent: Bool {
        isPresent(activeModel)
    }

    func url(for model: ModelPreset) -> URL {
        if let safe = resolvedFileURL(for: model.fileName) {
            return safe
        }
        let fallback = Self.sanitizedFileName(from: "\(model.id).bin", fallback: "model.bin")
        let candidate = modelsDirectory.appendingPathComponent(fallback, isDirectory: false)
        if Self.isPathInside(candidate, root: modelsDirectory) {
            return candidate
        }
        return modelsDirectory.appendingPathComponent("model.bin", isDirectory: false)
    }

    func isPresent(_ model: ModelPreset) -> Bool {
        let files = model.downloadFiles
        if files.isEmpty {
            let fileURL = url(for: model)
            guard Self.isPathInside(fileURL, root: modelsDirectory),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                  let size = attributes[.size] as? Int64 else {
                return false
            }
            return size > minimumBytes(for: model)
        }
        for file in files {
            guard let fileURL = resolvedFileURL(for: file.fileName),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                  let size = attributes[.size] as? Int64,
                  size > file.minBytes else {
                return false
            }
        }
        return true
    }

    func downloadedFileSizeLabel(for model: ModelPreset) -> String? {
        let files = model.downloadFiles
        var totalBytes: Int64 = 0
        if files.isEmpty {
            if let fileURL = resolvedFileURL(for: model.fileName),
               let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let size = attributes[.size] as? Int64 {
                totalBytes = size
            }
            guard totalBytes > minimumBytes(for: model) else { return nil }
        } else {
            for file in files {
                guard let fileURL = resolvedFileURL(for: file.fileName),
                      let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                      let size = attributes[.size] as? Int64,
                      size > file.minBytes else {
                    continue
                }
                totalBytes += size
            }
            guard totalBytes > 0 else { return nil }
        }
        let mb = Double(totalBytes) / (1024 * 1024)
        return L10n.tr("model.size.mb", mb)
    }

    // MARK: - Download

    static func isCurrentDownloadCallback(
        callbackTaskIdentifier: Int,
        callbackModelID: String?,
        currentTaskIdentifier: Int?,
        currentModelID: String?
    ) -> Bool {
        guard let callbackModelID, let currentModelID, let currentTaskIdentifier else { return false }
        return callbackTaskIdentifier == currentTaskIdentifier && callbackModelID == currentModelID
    }

    static func isCompletedDownloadFile(at url: URL, file: ModelRemoteFile) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if file.isGzip {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? Int64 else {
                return false
            }
            return size > file.minBytes
        }
        do {
            try verifyModelFile(
                at: url,
                fileName: file.remoteURL?.lastPathComponent ?? file.fileName,
                expectedSHA256: file.sha256,
                minBytes: file.minBytes
            )
            return true
        } catch {
            return false
        }
    }

    static func firstIncompleteDownloadIndex(in plan: [ModelRemoteFile], directory: URL) -> Int? {
        plan.firstIndex { file in
            guard let fileURL = resolvedFileURL(fileName: file.fileName, in: directory) else {
                return true
            }
            return !isCompletedDownloadFile(at: fileURL, file: file)
        }
    }

    func download(model: ModelPreset? = nil) {
        let target = model ?? activeModel
        let plan = target.downloadFiles
        guard !plan.isEmpty, plan.allSatisfy({ $0.remoteURL != nil }) else {
            DispatchQueue.main.async {
                self.onFinish?(target.id, .failure(ModelManagerError.missingRemoteURL))
            }
            return
        }
        guard plan.allSatisfy({ resolvedFileURL(for: $0.fileName) != nil }),
              resolvedFileURL(for: target.fileName) != nil else {
            DispatchQueue.main.async {
                self.onFinish?(target.id, .failure(ModelManagerError.invalidURL))
            }
            return
        }

        stateLock.lock()
        guard _downloadingModelID == nil else {
            stateLock.unlock()
            return
        }
        _downloadingModelID = target.id
        downloadPlan = plan
        downloadPlanIndex = 0
        let savedResumeData = plan.count == 1 ? resumeDataByModelID.removeValue(forKey: target.id) : nil
        stateLock.unlock()

        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        // Reuse already completed bundle files instead of downloading them again.
        let startIndex = Self.firstIncompleteDownloadIndex(in: plan, directory: modelsDirectory) ?? plan.count
        if startIndex >= plan.count {
            if let primary = resolvedFileURL(for: target.fileName) {
                finishDownload(modelID: target.id, result: .success(primary))
            } else {
                failDownload(modelID: target.id, error: ModelManagerError.invalidURL)
            }
            return
        }

        stateLock.lock()
        guard _downloadingModelID == target.id else {
            stateLock.unlock()
            return
        }
        downloadPlanIndex = startIndex
        stateLock.unlock()

        startDownloadTask(
            for: plan[startIndex],
            modelID: target.id,
            resumeData: startIndex == 0 ? savedResumeData : nil
        )
    }

    private func startDownloadTask(for file: ModelRemoteFile, modelID: String, resumeData: Data?) {
        guard let remoteURL = file.remoteURL else {
            failDownload(modelID: modelID, error: ModelManagerError.missingRemoteURL)
            return
        }
        guard resolvedFileURL(for: file.fileName) != nil else {
            failDownload(modelID: modelID, error: ModelManagerError.invalidURL)
            return
        }

        let downloadTask: URLSessionDownloadTask
        if let resumeData {
            Log.write("model download: resuming \(modelID) (\(resumeData.count) bytes resume data)")
            downloadTask = session.downloadTask(withResumeData: resumeData)
        } else {
            downloadTask = session.downloadTask(with: remoteURL)
        }
        downloadTask.taskDescription = modelID
        stateLock.lock()
        guard _downloadingModelID == modelID else {
            stateLock.unlock()
            downloadTask.cancel()
            return
        }
        self.task = downloadTask
        self.currentTaskID = downloadTask.taskIdentifier
        stateLock.unlock()
        downloadTask.resume()
    }

    private func failDownload(modelID: String, error: Error) {
        stateLock.lock()
        downloadPlan = []
        downloadPlanIndex = 0
        stateLock.unlock()
        finishDownload(modelID: modelID, result: .failure(error))
    }

    func cancel() {
        stateLock.lock()
        let activeTask = task
        let modelID = _downloadingModelID
        let wasBundle = downloadPlan.count > 1
        task = nil
        currentTaskID = nil
        _downloadingModelID = nil
        downloadPlan = []
        downloadPlanIndex = 0
        stateLock.unlock()
        if let activeTask {
            if wasBundle {
                // No cross-launch resume for bundles; let URLSession discard
                // the in-flight temporary file. Completed bundle files stay
                // in place and are reused on the next attempt.
                activeTask.cancel()
            } else {
                activeTask.cancel { [weak self] resumeData in
                    guard let self, let modelID, let resumeData, !resumeData.isEmpty else { return }
                    self.stateLock.lock()
                    // Don't store resume data from an old download over a newer one.
                    if self._downloadingModelID == nil {
                        self.resumeDataByModelID[modelID] = resumeData
                    }
                    self.stateLock.unlock()
                }
            }
        }
    }

    func hasResumeData(for modelID: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return resumeDataByModelID[modelID] != nil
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
        let baseFileName = Self.sanitizedFileName(from: rawFileName, fallback: "\(id).gguf")

        let collides = allModels.contains(where: { $0.fileName == baseFileName })
        var fileName = collides ? "\(id)-\(baseFileName)" : baseFileName
        if resolvedFileURL(for: fileName) == nil {
            fileName = "\(id).gguf"
        }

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
        minBytes: Int64 = 5_000_000,
        within directory: URL? = nil
    ) throws {
        if let directory, !isPathInside(url, root: directory) {
            throw ModelManagerError.invalidURL
        }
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
        let baseFileName = Self.sanitizedFileName(
            from: sourceURL.lastPathComponent,
            fallback: "local-\(UUID().uuidString.prefix(8)).bin"
        )
        try Self.verifyModelFile(
            at: sourceURL,
            fileName: baseFileName,
            minBytes: Self.localImportMinBytes
        )

        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let id = "local-\(UUID().uuidString.prefix(8))"

        // Never overwrite a built-in or existing custom model file; pick a
        // unique name instead of replacing files by basename.
        let sourceResolved = sourceURL.standardizedFileURL.resolvingSymlinksInPath()
        var fileName = baseFileName
        var attempt = 0
        while true {
            let modelCollision = allModels.contains(where: { $0.fileName == fileName })
            let destination = resolvedFileURL(for: fileName)
            let destinationResolved = destination?.standardizedFileURL.resolvingSymlinksInPath()
            let sameAsSource = destinationResolved == sourceResolved
            let diskCollision: Bool
            if let destinationResolved {
                diskCollision = !sameAsSource && FileManager.default.fileExists(atPath: destinationResolved.path)
            } else {
                diskCollision = true
            }
            if !modelCollision && !diskCollision && destination != nil {
                break
            }
            attempt += 1
            fileName = attempt == 1
                ? "\(id)-\(baseFileName)"
                : "\(id)-\(attempt)-\(baseFileName)"
        }

        guard let destination = resolvedFileURL(for: fileName) else {
            throw ModelManagerError.invalidURL
        }
        let destinationResolved = destination.standardizedFileURL.resolvingSymlinksInPath()
        if sourceResolved != destinationResolved {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destination)
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let bytes = (attrs?[.size] as? Int64) ?? 0
        let sizeLabel = bytes > 0 ? L10n.tr("model.size.mb", Double(bytes) / (1024 * 1024)) : L10n.tr("model.size.local")

        let rawDisplayName = sourceURL.deletingPathExtension().lastPathComponent
        let displayName = rawDisplayName.isEmpty ? baseFileName : rawDisplayName
        let preset = ModelPreset(
            id: id,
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
        let filesToRemove: [URL]
        if model.downloadFiles.isEmpty {
            if let fileURL = resolvedFileURL(for: model.fileName) {
                filesToRemove = [fileURL]
            } else {
                filesToRemove = []
            }
        } else {
            filesToRemove = model.downloadFiles.compactMap { resolvedFileURL(for: $0.fileName) }
        }
        for fileURL in filesToRemove {
            try? FileManager.default.removeItem(at: fileURL)
        }
        if model.isCustom {
            stateLock.lock()
            _customModels.removeAll { $0.id == model.id }
            let shouldResetActive = (_activeModelID == model.id)
            if shouldResetActive {
                _activeModelID = ModelPreset.builtIn[0].id
            }
            persistCustomModelsLocked(_customModels)
            if shouldResetActive {
                persistActiveModelLocked(_activeModelID)
            }
            stateLock.unlock()
        }
    }

    private func appendCustomModel(_ preset: ModelPreset) {
        stateLock.lock()
        _customModels.append(preset)
        persistCustomModelsLocked(_customModels)
        stateLock.unlock()
    }

    private func persistCustomModelsLocked(_ models: [ModelPreset]) {
        if let data = try? JSONEncoder().encode(models) {
            defaults.set(data, forKey: Keys.customModels)
        }
    }

    private func persistActiveModelLocked(_ modelID: String) {
        defaults.set(modelID, forKey: Keys.activeModelID)
    }

    // MARK: - URLSessionDownloadDelegate

    private func isCurrentDownloadTask(_ task: URLSessionTask, modelID: String?) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard self.task === task else { return false }
        return Self.isCurrentDownloadCallback(
            callbackTaskIdentifier: task.taskIdentifier,
            callbackModelID: modelID,
            currentTaskIdentifier: currentTaskID,
            currentModelID: _downloadingModelID
        )
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Allow redirects only to HTTPS URLs with a valid host; this blocks
        // downgrades to http and non-web schemes for both built-in and custom
        // downloads.
        guard let modelID = task.taskDescription,
              isCurrentDownloadTask(task, modelID: modelID),
              let url = request.url,
              Self.isAllowedRedirectURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    static func isAllowedRedirectURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return false
        }
        return true
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0,
              let modelID = downloadTask.taskDescription,
              isCurrentDownloadTask(downloadTask, modelID: modelID) else { return }
        stateLock.lock()
        let fileCount = max(1, downloadPlan.count)
        let fileIndex = downloadPlanIndex
        stateLock.unlock()
        let fileProgress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let progress = min(1.0, (Double(fileIndex) + fileProgress) / Double(fileCount))
        DispatchQueue.main.async { self.onProgress?(modelID, progress) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let modelID = downloadTask.taskDescription,
              isCurrentDownloadTask(downloadTask, modelID: modelID) else {
            // Stale callback from a cancelled/replaced download; ignore it.
            return
        }
        guard let target = allModels.first(where: { $0.id == modelID }) else {
            failDownload(modelID: modelID, error: ModelManagerError.invalidURL)
            return
        }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            failDownload(modelID: modelID, error: ModelManagerError.httpStatus(http.statusCode))
            return
        }

        stateLock.lock()
        let plan = downloadPlan
        let index = downloadPlanIndex
        stateLock.unlock()
        guard index < plan.count else {
            failDownload(modelID: modelID, error: ModelManagerError.invalidURL)
            return
        }
        let file = plan[index]
        let remoteFileName = file.remoteURL?.lastPathComponent ?? file.fileName

        do {
            try Self.verifyModelFile(
                at: location,
                fileName: remoteFileName,
                expectedSHA256: file.sha256,
                minBytes: file.minBytes
            )
            try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            guard let destination = resolvedFileURL(for: file.fileName) else {
                throw ModelManagerError.invalidURL
            }
            if file.isGzip {
                // Decompress into a temporary file in the models directory,
                // then move into place so failures never leave a partial model.
                let tempDestination = destination
                    .deletingLastPathComponent()
                    .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).part")
                guard Self.isPathInside(tempDestination, root: modelsDirectory) else {
                    throw ModelManagerError.invalidURL
                }
                defer { try? FileManager.default.removeItem(at: tempDestination) }
                var err = [CChar](repeating: 0, count: 512)
                let ok = ruspher_gunzip_file(location.path, tempDestination.path, &err, err.count)
                guard ok == 1 else {
                    throw NSError(
                        domain: "Ruspher",
                        code: 4,
                        userInfo: [NSLocalizedDescriptionKey: String(cString: err)]
                    )
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: tempDestination, to: destination)
            } else {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: location, to: destination)
            }

            let nextIndex = index + 1
            if nextIndex < plan.count {
                stateLock.lock()
                guard _downloadingModelID == modelID else {
                    stateLock.unlock()
                    return
                }
                downloadPlanIndex = nextIndex
                let nextFile = downloadPlan.count > nextIndex ? downloadPlan[nextIndex] : nil
                stateLock.unlock()
                if let nextFile {
                    startDownloadTask(for: nextFile, modelID: modelID, resumeData: nil)
                } else {
                    failDownload(modelID: modelID, error: ModelManagerError.missingRemoteURL)
                }
            } else {
                guard let primaryDestination = resolvedFileURL(for: target.fileName) else {
                    throw ModelManagerError.invalidURL
                }
                finishDownload(modelID: modelID, result: .success(primaryDestination))
            }
        } catch {
            failDownload(modelID: modelID, error: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        guard let modelID = task.taskDescription,
              isCurrentDownloadTask(task, modelID: modelID) else {
            // Ignore cancellation/error callbacks belonging to an old task.
            return
        }
        let nsError = error as NSError
        stateLock.lock()
        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           !resumeData.isEmpty,
           downloadPlan.count <= 1 {
            resumeDataByModelID[modelID] = resumeData
        }
        downloadPlan = []
        downloadPlanIndex = 0
        stateLock.unlock()
        finishDownload(modelID: modelID, result: .failure(error))
    }

    private func finishDownload(modelID: String, result: Result<URL, Error>) {
        stateLock.lock()
        guard _downloadingModelID == modelID else {
            stateLock.unlock()
            return
        }
        task = nil
        currentTaskID = nil
        _downloadingModelID = nil
        downloadPlan = []
        downloadPlanIndex = 0
        if case .success = result {
            resumeDataByModelID.removeValue(forKey: modelID)
        }
        stateLock.unlock()

        DispatchQueue.main.async {
            if case .success = result {
                self.onProgress?(modelID, 1.0)
            }
            self.onFinish?(modelID, result)
        }
    }
}
