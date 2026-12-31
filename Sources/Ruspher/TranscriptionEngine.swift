import CTinyASR
import Foundation
import TranscribeCpp

/// Wraps the transcribe.cpp model + session. One serial queue owns the session,
/// because a Session must not be used concurrently.
final class TranscriptionEngine {
    struct ModelLimits {
        var modelMaxAudioSeconds: Double
        var sessionMaxAudioSeconds: Double
        var supportsLongForm: Bool
    }

    private var model: Model?
    private var session: Session?
    private var tinyModels: OpaquePointer?
    private var tinyLid: OpaquePointer?
    private var tinyLanguages: [String] = []
    private var tinyDefaultLanguage = "ru"
    private var loadedPath: String?
    private let queue = DispatchQueue(label: "dev.ruspher.asr", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let stateLock = NSLock()

    private var _isReady = false
    private var _limits: ModelLimits?
    private var _loadedArch: String?
    private var _loadedVariant: String?

    var isReady: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isReady
    }

    var limits: ModelLimits? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _limits
    }

    var loadedArch: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _loadedArch
    }

    var loadedVariant: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _loadedVariant
    }

    init() {
        queue.setSpecific(key: queueKey, value: true)
    }

    deinit {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            releaseResources()
        } else {
            queue.sync { self.releaseResources() }
        }
    }

    private func releaseResources() {
        session = nil
        model = nil
        releaseTinyASR()
    }

    /// Maximum chunk length derived from the tightest positive model/session
    /// limit, leaving a small safety margin below the hard cap.
    static func effectiveChunkSeconds(limits: ModelLimits?, preferredMaximum: Double = 60) -> Double {
        var cap = preferredMaximum
        if let limits {
            if limits.modelMaxAudioSeconds > 0 {
                cap = min(cap, limits.modelMaxAudioSeconds)
            }
            if limits.sessionMaxAudioSeconds > 0 {
                cap = min(cap, limits.sessionMaxAudioSeconds)
            }
        }
        guard cap.isFinite, cap > 0 else { return preferredMaximum }
        let margin = min(2.0, cap * 0.1)
        return max(0.1, cap - margin)
    }

    /// Optimal inference thread count based on Apple Silicon performance cores.
    static func optimalThreadCount() -> Int {
        var perfCores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &perfCores, &size, nil, 0) == 0, perfCores > 0 {
            return max(2, min(8, Int(perfCores)))
        }
        return max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
    }

    private func setLoadedState(ready: Bool, limits: ModelLimits?, arch: String?, variant: String?, path: String?) {
        stateLock.lock()
        _isReady = ready
        _limits = limits
        _loadedArch = arch
        _loadedVariant = variant
        loadedPath = path
        stateLock.unlock()
    }

    // MARK: - Loading

    private func performLoad(at path: String) throws {
        stateLock.lock()
        let previousPath = self.loadedPath
        stateLock.unlock()

        // Release the previous session before its owning model so Metal buffers
        // are freed prior to allocating the replacement model.
        setLoadedState(ready: false, limits: nil, arch: nil, variant: nil, path: nil)
        self.session = nil
        self.model = nil
        releaseTinyASR()

        do {
            try loadIntoActiveSession(at: path)
        } catch {
            // If switching models fails, attempt to restore the previously working model
            // so the user isn't left stranded without dictation.
            if let previousPath, previousPath != path, FileManager.default.fileExists(atPath: previousPath) {
                Log.write("model load failed; rolling back to previous model")
                do {
                    try loadIntoActiveSession(at: previousPath)
                } catch let rollbackError {
                    Log.write("model rollback failed: \(rollbackError.localizedDescription)")
                }
            }
            throw error
        }
    }

    private func loadIntoActiveSession(at path: String) throws {
        if path.lowercased().hasSuffix(".tzf") {
            try loadTinyASRModel(at: path)
        } else {
            try loadTranscribeCppModel(at: path)
        }
    }

    private func loadTranscribeCppModel(at path: String) throws {
        try? Transcribe.initBackends()

        let options: ModelOptions
        if Transcribe.backendAvailable(.metal) {
            options = ModelOptions(backend: .metal)
        } else {
            options = ModelOptions(backend: .cpuAccel)
        }

        let model = try Model(path: path, options: options)
        guard model.roles.contains(.asr) else {
            throw NSError(
                domain: "Ruspher",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("model.error.not_asr")]
            )
        }

        let threads = Self.optimalThreadCount()
        let session = try model.session(SessionOptions(nThreads: Int32(threads)))

        // Warm up Metal kernels so the first real dictation doesn't pay the
        // one-time shader compilation cost.
        _ = try? session.run([Float](repeating: 0, count: 8_000), options: RunOptions(timestamps: .none))

        let capabilities = try? model.capabilities
        let sessionLimits = session.limits
        let limits = ModelLimits(
            modelMaxAudioSeconds: Double(capabilities?.maxAudioMs ?? 0) / 1000,
            sessionMaxAudioSeconds: Double(sessionLimits.effectiveMaxAudioMs) / 1000,
            supportsLongForm: model.supports(.longForm)
        )
        let modelLimit = limits.modelMaxAudioSeconds > 0
            ? String(format: "%.1fs", limits.modelMaxAudioSeconds)
            : "unbounded"
        let sessionLimit = limits.sessionMaxAudioSeconds > 0
            ? String(format: "%.1fs", limits.sessionMaxAudioSeconds)
            : "unbounded"
        Log.write("model loaded arch=\(model.arch) variant=\(model.variant) threads=\(threads) limits: model=\(modelLimit) session=\(sessionLimit) longForm=\(limits.supportsLongForm ? "yes" : "no")")

        self.model = model
        self.session = session
        setLoadedState(ready: true, limits: limits, arch: model.arch, variant: model.variant, path: path)
    }

    // MARK: - TinyASR backend

    private func tinyASRError(_ message: String, code: Int = 2) -> NSError {
        NSError(domain: "Ruspher", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func releaseTinyASR() {
        if let lid = tinyLid {
            tinylid_free(lid)
            tinyLid = nil
        }
        if let models = tinyModels {
            tinyasr_free(models)
            tinyModels = nil
        }
        tinyLanguages = []
        tinyDefaultLanguage = "ru"
    }

    private func loadTinyASRModel(at path: String) throws {
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        let vadPath = directory.appendingPathComponent("silero_vad.onnx").path
        let paraPath = directory.appendingPathComponent("tinypar.tpar").path
        let lidPath = directory.appendingPathComponent("tinylid.bin").path

        guard FileManager.default.fileExists(atPath: vadPath) else {
            throw tinyASRError("TinyASR: missing silero_vad.onnx next to \(URL(fileURLWithPath: path).lastPathComponent)")
        }

        var err = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(path, vadPath, &err, err.count) else {
            throw tinyASRError("TinyASR: \(String(cString: err))")
        }

        let threads = UInt32(Self.optimalThreadCount())
        tinyasr_set_threads(models, threads)

        if FileManager.default.fileExists(atPath: paraPath) {
            var paraErr = [CChar](repeating: 0, count: 512)
            if tinyasr_set_para_file(models, paraPath, &paraErr, paraErr.count) != 1 {
                Log.write("TinyASR: tinypar load failed: \(String(cString: paraErr))")
            }
        }

        var lid: OpaquePointer?
        if FileManager.default.fileExists(atPath: lidPath),
           let lidData = try? Data(contentsOf: URL(fileURLWithPath: lidPath)),
           !lidData.isEmpty {
            let loadedLid = lidData.withUnsafeBytes { raw -> OpaquePointer? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return tinylid_load(base, lidData.count)
            }
            if let loadedLid {
                tinylid_set_threads(loadedLid, threads)
                if let vadData = try? Data(contentsOf: URL(fileURLWithPath: vadPath)), !vadData.isEmpty {
                    let vadBytes = Array(vadData)
                    let vadOK = vadBytes.withUnsafeBufferPointer { buf in
                        tinylid_set_vad(loadedLid, buf.baseAddress, buf.count)
                    }
                    if vadOK != 0 {
                        Log.write("TinyASR: tinylid failed to accept silero_vad.onnx")
                    }
                }
                lid = loadedLid
            } else {
                Log.write("TinyASR: tinylid.bin failed to load; Russian will be used")
            }
        }

        let langCount = tinyasr_lang_count(models)
        var languages: [String] = []
        languages.reserveCapacity(Int(langCount))
        for index in 0..<langCount {
            if let code = tinyasr_lang(models, index) {
                languages.append(String(cString: code))
            }
        }
        let defaultLanguage: String
        if languages.contains("ru") {
            defaultLanguage = "ru"
        } else {
            defaultLanguage = languages.first ?? "ru"
        }

        self.tinyModels = models
        self.tinyLid = lid
        self.tinyLanguages = languages
        self.tinyDefaultLanguage = defaultLanguage

        let limits = ModelLimits(
            modelMaxAudioSeconds: 0,
            sessionMaxAudioSeconds: 0,
            supportsLongForm: true
        )
        let variant = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        Log.write("model loaded arch=tinyasr variant=\(variant) threads=\(threads) languages=\(languages.joined(separator: ",")) lid=\(lid != nil ? "yes" : "no")")
        setLoadedState(ready: true, limits: limits, arch: "tinyasr", variant: variant, path: path)
    }

    private func detectTinyASRLanguage(_ pcm: [Float]) -> String {
        guard let lid = tinyLid, !tinyLanguages.isEmpty, !pcm.isEmpty else {
            return tinyDefaultLanguage
        }
        let prefix = pcm.count > 16_000 * 60 ? Array(pcm.prefix(16_000 * 60)) : pcm
        let candidates = tinyLanguages.joined(separator: ",")
        var langBuffer = [CChar](repeating: 0, count: 32)
        var probability: Float = 0
        let detected: Int32 = prefix.withUnsafeBufferPointer { audio in
            langBuffer.withUnsafeMutableBufferPointer { out in
                tinylid_detect(
                    lid,
                    audio.baseAddress,
                    audio.count,
                    candidates,
                    out.baseAddress,
                    out.count,
                    &probability
                )
            }
        }
        if detected == 1 {
            let code = String(cString: langBuffer)
            if tinyLanguages.contains(code) {
                return code
            }
        }
        return tinyDefaultLanguage
    }

    private func parseTinyASRPiece(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return array.compactMap { $0["text"] as? String }
    }

    private func joinTinyASRSegments(_ segments: [String]) -> String {
        var result = ""
        for raw in segments {
            var newlineCount = 0
            for character in raw {
                if character == "\n" { newlineCount += 1 } else { break }
            }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if result.isEmpty {
                result = text
            } else if newlineCount > 0 {
                result += String(repeating: "\n", count: min(newlineCount, 2)) + text
            } else {
                result += " " + text
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func performTinyASRTranscribe(
        models: OpaquePointer,
        pcm: [Float],
        language: String,
        shouldCancel: (() -> Bool)?,
        onProgress: ((Double) -> Void)?
    ) throws -> String {
        var err = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models, language, 0, &err, err.count) else {
            throw tinyASRError("TinyASR: \(String(cString: err))")
        }
        defer { tinyasr_file_free(file) }

        var segments: [String] = []
        func drain() {
            while let piece = tinyasr_file_next(file) {
                segments.append(contentsOf: parseTinyASRPiece(String(cString: piece)))
            }
        }

        let chunkSize = 16_000
        var offset = 0
        while offset < pcm.count {
            if shouldCancel?() == true { throw CancellationError() }
            let end = min(offset + chunkSize, pcm.count)
            pcm[offset..<end].withUnsafeBufferPointer { buffer in
                tinyasr_file_push(file, buffer.baseAddress, buffer.count)
            }
            offset = end
            drain()
            if let onProgress {
                onProgress(Double(offset) / Double(max(1, pcm.count)))
            }
        }
        if shouldCancel?() == true { throw CancellationError() }
        tinyasr_file_finish(file)
        drain()
        return joinTinyASRSegments(segments)
    }

    func loadModel(at path: String, completion: ((Result<String, Error>) -> Void)? = nil) {
        queue.async {
            do {
                try self.performLoad(at: path)
                let arch = self.loadedArch ?? ""
                DispatchQueue.main.async { completion?(.success(arch)) }
            } catch {
                Log.write("model load failed: \(error.localizedDescription)")
                DispatchQueue.main.async { completion?(.failure(error)) }
            }
        }
    }

    func loadModelSync(at path: String) throws {
        var thrown: Error?
        let semaphore = DispatchSemaphore(value: 0)
        queue.async {
            do {
                try self.performLoad(at: path)
            } catch {
                thrown = error
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let thrown { throw thrown }
    }

    // MARK: - Transcription

    private func performTranscribe(_ pcm: [Float], shouldCancel: (() -> Bool)? = nil) throws -> String {
        if shouldCancel?() == true { throw CancellationError() }
        if let models = self.tinyModels {
            let language = detectTinyASRLanguage(pcm)
            let text = try performTinyASRTranscribe(
                models: models,
                pcm: pcm,
                language: language,
                shouldCancel: shouldCancel,
                onProgress: nil
            )
            if shouldCancel?() == true { throw CancellationError() }
            return text
        }
        guard let session = self.session else {
            throw NSError(
                domain: "Ruspher",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("model.error.not_loaded")]
            )
        }
        let transcript = try session.run(pcm, options: RunOptions(timestamps: .none))
        if shouldCancel?() == true { throw CancellationError() }
        return transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Applies model/session length limits to any clip (live or file), splitting
    /// on quiet boundaries when needed and checking cancellation per chunk.
    private func performTranscribeLong(
        _ pcm: [Float],
        shouldCancel: (() -> Bool)?,
        onProgress: ((Double) -> Void)?
    ) throws -> String {
        if shouldCancel?() == true { throw CancellationError() }
        if let models = self.tinyModels {
            let language = detectTinyASRLanguage(pcm)
            let text = try performTinyASRTranscribe(
                models: models,
                pcm: pcm,
                language: language,
                shouldCancel: shouldCancel,
                onProgress: { fraction in
                    if let onProgress {
                        DispatchQueue.main.async { onProgress(fraction) }
                    }
                }
            )
            if shouldCancel?() == true { throw CancellationError() }
            if let onProgress {
                DispatchQueue.main.async { onProgress(1.0) }
            }
            return text
        }

        guard self.session != nil else {
            throw NSError(
                domain: "Ruspher",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("model.error.not_loaded")]
            )
        }

        let maxSeconds = Self.effectiveChunkSeconds(limits: self.limits)
        let chunks = AudioFile.splitIntoChunks(pcm, maxChunkSeconds: maxSeconds)
        guard !chunks.isEmpty else { return "" }

        if chunks.count == 1 {
            if shouldCancel?() == true { throw CancellationError() }
            let text = try performTranscribe(pcm, shouldCancel: shouldCancel)
            if let onProgress {
                DispatchQueue.main.async { onProgress(1.0) }
            }
            return text
        }

        var parts: [String] = []
        parts.reserveCapacity(chunks.count)
        for (index, slice) in chunks.enumerated() {
            if shouldCancel?() == true { throw CancellationError() }
            let piece = try performTranscribe(Array(slice), shouldCancel: shouldCancel)
            if !piece.isEmpty {
                parts.append(piece)
            }
            if let onProgress {
                let fraction = Double(index + 1) / Double(chunks.count)
                DispatchQueue.main.async { onProgress(fraction) }
            }
        }
        return parts.joined(separator: " ")
    }

    func transcribe(
        _ pcm: [Float],
        shouldCancel: (() -> Bool)? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        queue.async {
            let result = Result {
                try self.performTranscribeLong(pcm, shouldCancel: shouldCancel, onProgress: nil)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Transcribes arbitrarily long 16 kHz mono PCM by splitting on quiet boundaries
    /// when the clip exceeds the model/session effective limit (or `chunkSeconds`).
    func transcribeLongAudio(
        _ pcm: [Float],
        shouldCancel: (() -> Bool)? = nil,
        onProgress: ((Double) -> Void)? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        queue.async {
            let result = Result {
                try self.performTranscribeLong(pcm, shouldCancel: shouldCancel, onProgress: onProgress)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Transcribes a raw little-endian Float32 16 kHz mono PCM file in bounded
    /// windows so long recordings are never fully materialized in memory.
    func transcribeLongAudioFile(
        _ url: URL,
        sampleCount: Int,
        shouldCancel: (() -> Bool)? = nil,
        onProgress: ((Double) -> Void)? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        queue.async {
            let result = Result {
                try self.performTranscribeLongFile(
                    url,
                    sampleCount: sampleCount,
                    shouldCancel: shouldCancel,
                    onProgress: onProgress
                )
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func decodePCMFloats(_ data: Data) -> [Float] {
        let byteCount = (data.count / MemoryLayout<Float>.stride) * MemoryLayout<Float>.stride
        let count = byteCount / MemoryLayout<Float>.stride
        guard count > 0 else { return [] }
        var floats = [Float](repeating: 0, count: count)
        floats.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            data.copyBytes(to: base, count: byteCount)
        }
        return floats
    }

    private func performTranscribeLongFile(
        _ url: URL,
        sampleCount: Int,
        shouldCancel: (() -> Bool)?,
        onProgress: ((Double) -> Void)?
    ) throws -> String {
        if shouldCancel?() == true { throw CancellationError() }
        guard sampleCount > 0 else { return "" }

        if let models = self.tinyModels {
            return try performTinyASRTranscribeFile(
                models: models,
                url: url,
                sampleCount: sampleCount,
                shouldCancel: shouldCancel,
                onProgress: onProgress
            )
        }

        guard self.session != nil else {
            throw NSError(
                domain: "Ruspher",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("model.error.not_loaded")]
            )
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let maxSeconds = Self.effectiveChunkSeconds(limits: self.limits)
        let maxSamples = max(1, Int(maxSeconds * AudioResampler.targetSampleRate))
        let windowSamples = maxSamples * 2
        let windowBytes = windowSamples * MemoryLayout<Float>.stride

        var carry: [Float] = []
        var processed = 0
        var parts: [String] = []
        var reachedEOF = false

        func reportProgress() {
            guard let onProgress else { return }
            let fraction = min(1.0, Double(processed) / Double(max(1, sampleCount)))
            DispatchQueue.main.async { onProgress(fraction) }
        }

        func processWindow(_ samples: [Float], flush: Bool) throws {
            let chunks = AudioFile.splitIntoChunks(samples, maxChunkSeconds: maxSeconds)
            let slices = flush ? Array(chunks) : Array(chunks.dropLast())
            for slice in slices {
                if shouldCancel?() == true { throw CancellationError() }
                let piece = try performTranscribe(Array(slice), shouldCancel: shouldCancel)
                if !piece.isEmpty {
                    parts.append(piece)
                }
                processed += slice.count
                reportProgress()
            }
            if !flush, let last = chunks.last {
                carry = Array(last)
            } else {
                carry = []
            }
        }

        while !reachedEOF {
            if shouldCancel?() == true { throw CancellationError() }
            let data = try handle.read(upToCount: windowBytes) ?? Data()
            let floats = Self.decodePCMFloats(data)
            reachedEOF = floats.isEmpty || data.count < windowBytes || floats.count < windowSamples
            if floats.isEmpty {
                if !carry.isEmpty {
                    try processWindow(carry, flush: true)
                }
                break
            }
            let combined = carry + floats
            carry = []
            if combined.count <= maxSamples {
                carry = combined
                if reachedEOF {
                    try processWindow(carry, flush: true)
                }
                continue
            }
            try processWindow(combined, flush: false)
            if reachedEOF, !carry.isEmpty {
                try processWindow(carry, flush: true)
            }
        }

        if shouldCancel?() == true { throw CancellationError() }
        if let onProgress {
            DispatchQueue.main.async { onProgress(1.0) }
        }
        return parts.joined(separator: " ")
    }

    private func performTinyASRTranscribeFile(
        models: OpaquePointer,
        url: URL,
        sampleCount: Int,
        shouldCancel: (() -> Bool)?,
        onProgress: ((Double) -> Void)?
    ) throws -> String {
        // Detect language from up to the first 60 seconds.
        let prefixLimit = min(sampleCount, 16_000 * 60)
        var prefix: [Float] = []
        do {
            let probe = try FileHandle(forReadingFrom: url)
            defer { try? probe.close() }
            let data = try probe.read(upToCount: prefixLimit * MemoryLayout<Float>.stride) ?? Data()
            prefix = Self.decodePCMFloats(data)
        }
        let language = detectTinyASRLanguage(prefix)
        if shouldCancel?() == true { throw CancellationError() }

        var err = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models, language, 0, &err, err.count) else {
            throw tinyASRError("TinyASR: \(String(cString: err))")
        }
        defer { tinyasr_file_free(file) }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var segments: [String] = []
        func drain() {
            while let piece = tinyasr_file_next(file) {
                segments.append(contentsOf: parseTinyASRPiece(String(cString: piece)))
            }
        }

        let chunkSamples = 16_000
        let chunkBytes = chunkSamples * MemoryLayout<Float>.stride
        var processed = 0
        while processed < sampleCount {
            if shouldCancel?() == true { throw CancellationError() }
            let data = try handle.read(upToCount: chunkBytes) ?? Data()
            let block = Self.decodePCMFloats(data)
            if block.isEmpty { break }
            block.withUnsafeBufferPointer { buffer in
                tinyasr_file_push(file, buffer.baseAddress, buffer.count)
            }
            processed += block.count
            drain()
            if let onProgress {
                let fraction = Double(processed) / Double(max(1, sampleCount))
                DispatchQueue.main.async { onProgress(fraction) }
            }
        }
        if shouldCancel?() == true { throw CancellationError() }
        tinyasr_file_finish(file)
        drain()
        if let onProgress {
            DispatchQueue.main.async { onProgress(1.0) }
        }
        return joinTinyASRSegments(segments)
    }

    func transcribeSync(_ pcm: [Float]) throws -> String {
        var outcome: Result<String, Error>!
        let semaphore = DispatchSemaphore(value: 0)
        queue.async {
            outcome = Result {
                try self.performTranscribeLong(pcm, shouldCancel: nil, onProgress: nil)
            }
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome.get()
    }
}
