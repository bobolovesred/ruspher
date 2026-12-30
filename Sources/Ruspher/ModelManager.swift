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
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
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
        let files = model.downloadFiles
        if files.isEmpty {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: model).path),
                  let size = attributes[.size] as? Int64 else {
                return false
            }
            return size > 5_000_000
        }
        for file in files {
            let fileURL = modelsDirectory.appendingPathComponent(file.fileName)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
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
            if let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: model).path),
               let size = attributes[.size] as? Int64 {
                totalBytes = size
            }
        } else {
            for file in files {
                let fileURL = modelsDirectory.appendingPathComponent(file.fileName)
                if let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                   let size = attributes[.size] as? Int64,
                   size > file.minBytes {
                    totalBytes += size
                }
            }
        }
        guard totalBytes > 5_000_000 else { return nil }
        let mb = Double(totalBytes) / (1024 * 1024)
        return L10n.tr("model.size.mb", mb)
    }

    // MARK: - Download

    func download(model: ModelPreset? = nil) {
        let target = model ?? activeModel
        let plan = target.downloadFiles
        guard !plan.isEmpty, plan.allSatisfy({ $0.remoteURL != nil }) else {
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
        downloadPlan = plan
        downloadPlanIndex = 0
        let savedResumeData = plan.count == 1 ? resumeDataByModelID.removeValue(forKey: target.id) : nil
        stateLock.unlock()

        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        startDownloadTask(for: plan[0], modelID: target.id, resumeData: savedResumeData)
    }

    private func startDownloadTask(for file: ModelRemoteFile, modelID: String, resumeData: Data?) {
        guard let remoteURL = file.remoteURL else {
            failDownload(modelID: modelID, error: ModelManagerError.missingRemoteURL)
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
        self.task = downloadTask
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
        _downloadingModelID = nil
        downloadPlan = []
        downloadPlanIndex = 0
        stateLock.unlock()
        if let activeTask {
            activeTask.cancel { [weak self] resumeData in
                guard let self, let modelID, !wasBundle, let resumeData, !resumeData.isEmpty else { return }
                self.stateLock.lock()
                self.resumeDataByModelID[modelID] = resumeData
                self.stateLock.unlock()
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
        try Self.verifyModelFile(at: sourceURL, fileName: fileName, minBytes: 1_024)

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
        let filesToRemove = model.downloadFiles.isEmpty
            ? [url(for: model)]
            : model.downloadFiles.map { modelsDirectory.appendingPathComponent($0.fileName) }
        for fileURL in filesToRemove {
            try? FileManager.default.removeItem(at: fileURL)
        }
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
        let modelID = downloadTask.taskDescription ?? activeModelID
        guard let target = allModels.first(where: { $0.id == modelID }) else {
            finishDownload(modelID: modelID, result: .failure(ModelManagerError.invalidURL))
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
            finishDownload(modelID: modelID, result: .failure(ModelManagerError.invalidURL))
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
            let destination = modelsDirectory.appendingPathComponent(file.fileName)
            if file.isGzip {
                var err = [CChar](repeating: 0, count: 512)
                let ok = ruspher_gunzip_file(location.path, destination.path, &err, err.count)
                guard ok == 1 else {
                    throw NSError(
                        domain: "Ruspher",
                        code: 4,
                        userInfo: [NSLocalizedDescriptionKey: String(cString: err)]
                    )
                }
            } else {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
            }

            let nextIndex = index + 1
            if nextIndex < plan.count {
                stateLock.lock()
                downloadPlanIndex = nextIndex
                let nextFile = downloadPlan.count > nextIndex ? downloadPlan[nextIndex] : nil
                stateLock.unlock()
                if let nextFile {
                    startDownloadTask(for: nextFile, modelID: modelID, resumeData: nil)
                } else {
                    failDownload(modelID: modelID, error: ModelManagerError.missingRemoteURL)
                }
            } else {
                let primaryDestination = modelsDirectory.appendingPathComponent(target.fileName)
                finishDownload(modelID: modelID, result: .success(primaryDestination))
            }
        } catch {
            failDownload(modelID: modelID, error: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let modelID = task.taskDescription ?? activeModelID
        let nsError = error as NSError
        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           !resumeData.isEmpty {
            stateLock.lock()
            if downloadPlan.count <= 1 {
                resumeDataByModelID[modelID] = resumeData
            }
            stateLock.unlock()
        }
        stateLock.lock()
        downloadPlan = []
        downloadPlanIndex = 0
        stateLock.unlock()
        finishDownload(modelID: modelID, result: .failure(error))
    }

    private func finishDownload(modelID: String, result: Result<URL, Error>) {
        stateLock.lock()
        task = nil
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
