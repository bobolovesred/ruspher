import AppKit
import Foundation

/// Owns ASR model selection, loading, downloading, importing, and deletion.
/// Keeps model lifecycle orchestration out of `AppDelegate`.
final class ModelCoordinator {
    private let state: AppState
    private let engine: TranscriptionEngine
    private let overlay: OverlayController
    private let canSwitchModel: () -> Bool
    private let onMenuRefresh: () -> Void
    private let onFirstRunReady: () -> Void

    private(set) var isLoadingModel = false
    private var downloadGeneration: UInt64 = 0

    static func shouldAcceptDownloadCallback(
        generation: UInt64,
        expectedGeneration: UInt64,
        modelID: String,
        currentDownloadingModelID: String?
    ) -> Bool {
        generation == expectedGeneration && currentDownloadingModelID == modelID
    }

    static func rollbackTarget(
        previousModel: ModelPreset?,
        failedModel: ModelPreset,
        engineReady: Bool
    ) -> ModelPreset? {
        guard engineReady, let previousModel, previousModel.id != failedModel.id else {
            return nil
        }
        return previousModel
    }

    static func deletionAllowed(isActive: Bool, canSwitchModel: Bool) -> Bool {
        !isActive || canSwitchModel
    }

    init(
        state: AppState,
        engine: TranscriptionEngine,
        overlay: OverlayController,
        canSwitchModel: @escaping () -> Bool,
        onMenuRefresh: @escaping () -> Void,
        onFirstRunReady: @escaping () -> Void
    ) {
        self.state = state
        self.engine = engine
        self.overlay = overlay
        self.canSwitchModel = canSwitchModel
        self.onMenuRefresh = onMenuRefresh
        self.onFirstRunReady = onFirstRunReady
    }

    func prepareModel() {
        state.syncModelsFromManager()
        let active = ModelManager.shared.activeModel
        guard ModelManager.shared.isPresent(active) else {
            state.modelReady = false
            state.setStatus(key: "model.status.not_downloaded")
            onMenuRefresh()
            return
        }
        loadModel(active, notify: false)
    }

    func selectAndLoadModel(_ preset: ModelPreset, notify: Bool, completion: ((Bool) -> Void)? = nil) {
        guard canSwitchModel() else {
            overlay.message(L10n.tr("overlay.finish_dictation"), autoHide: 1.8)
            completion?(false)
            return
        }
        guard !isLoadingModel else {
            overlay.message(L10n.tr("overlay.model_loading"), autoHide: 1.8)
            completion?(false)
            return
        }
        let previousModel = ModelManager.shared.activeModel
        ModelManager.shared.activeModelID = preset.id
        state.syncModelsFromManager()

        guard ModelManager.shared.isPresent(preset) else {
            state.modelReady = false
            state.setStatus(key: "model.status.not_downloaded")
            onMenuRefresh()
            completion?(false)
            return
        }
        loadModel(preset, notify: notify, previousModel: previousModel, completion: completion)
    }

    func loadModel(
        _ preset: ModelPreset,
        notify: Bool,
        previousModel: ModelPreset? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        guard !isLoadingModel else {
            completion?(false)
            return
        }
        isLoadingModel = true
        state.modelLoading = true
        state.lastError = nil
        state.setStatus(key: "model.status.loading", arg: preset.name)
        state.modelReady = false
        onMenuRefresh()

        let url = ModelManager.shared.url(for: preset)
        engine.loadModel(at: url.path) { [weak self] result in
            guard let self else { return }
            self.isLoadingModel = false
            self.state.modelLoading = false
            switch result {
            case .success(let arch):
                Log.write("model load success name=\(preset.name) arch=\(arch)")
                self.state.modelReady = true
                self.state.loadedArch = arch
                self.state.setStatus(key: "model.status.ready")
                self.overlay.model.accentHex = preset.accentHex
                self.onMenuRefresh()
                if notify {
                    self.overlay.message(L10n.tr("overlay.model_ready_named", preset.name), autoHide: 1.6)
                } else {
                    self.onFirstRunReady()
                }
                completion?(true)
            case .failure(let error):
                Log.write("model load failed name=\(preset.name) error=\(error)")
                if let restored = Self.rollbackTarget(
                    previousModel: previousModel,
                    failedModel: preset,
                    engineReady: self.engine.isReady
                ) {
                    // TranscriptionEngine rolled back to the previous model;
                    // keep coordinator state in sync so dictation stays usable.
                    Log.write("model load failed; state restored to previous model \(restored.name)")
                    ModelManager.shared.activeModelID = restored.id
                    self.state.syncModelsFromManager()
                    self.state.modelReady = true
                    self.state.loadedArch = self.engine.loadedArch
                    self.state.lastError = nil
                    self.state.setStatus(key: "model.status.ready")
                    self.overlay.model.accentHex = restored.accentHex
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.model_error"), autoHide: 2.5)
                    completion?(false)
                    return
                }
                self.state.modelReady = false
                self.state.loadedArch = nil
                self.state.setStatus(key: "model.status.load_error")
                self.state.lastError = "\(preset.name): \(error.localizedDescription)"
                self.onMenuRefresh()
                self.overlay.message(L10n.tr("overlay.model_error"), autoHide: 2.5)
                completion?(false)
            }
        }
    }

    func downloadModel(_ preset: ModelPreset? = nil) {
        let target = preset ?? state.activeModel
        guard !state.modelDownloading else { return }
        state.modelDownloading = true
        state.downloadingModelID = target.id
        state.downloadProgress = 0
        state.lastError = nil
        if target.id == state.activeModelID {
            state.setStatus(key: "model.status.downloading", arg: target.name)
        }
        onMenuRefresh()

        downloadGeneration &+= 1
        let generation = downloadGeneration

        ModelManager.shared.onProgress = { [weak self] modelID, progress in
            guard let self,
                  Self.shouldAcceptDownloadCallback(
                      generation: generation,
                      expectedGeneration: self.downloadGeneration,
                      modelID: modelID,
                      currentDownloadingModelID: self.state.downloadingModelID
                  ) else { return }
            self.state.downloadProgress = progress
        }
        ModelManager.shared.onFinish = { [weak self] modelID, result in
            guard let self,
                  Self.shouldAcceptDownloadCallback(
                      generation: generation,
                      expectedGeneration: self.downloadGeneration,
                      modelID: modelID,
                      currentDownloadingModelID: self.state.downloadingModelID
                  ) else { return }
            self.state.modelDownloading = false
            self.state.downloadingModelID = nil
            self.state.syncModelsFromManager()
            let finished = self.state.models.first(where: { $0.id == modelID }) ?? target

            switch result {
            case .success:
                self.selectAndLoadModel(finished, notify: true)
            case .failure(let error):
                if (error as NSError).code == NSURLErrorCancelled {
                    self.state.setStatus(key: self.state.modelReady ? "model.status.ready" : "model.status.download_cancelled")
                } else {
                    if finished.id == self.state.activeModelID {
                        self.state.setStatus(key: "model.status.download_error")
                    }
                    self.state.lastError = error.localizedDescription
                }
                self.onMenuRefresh()
            }
        }

        ModelManager.shared.download(model: target)
    }

    func cancelDownload() {
        downloadGeneration &+= 1
        ModelManager.shared.cancel()
        state.modelDownloading = false
        state.downloadingModelID = nil
        state.downloadProgress = 0
        state.setStatus(key: state.modelReady ? "model.status.ready" : "model.status.download_cancelled")
        onMenuRefresh()
    }

    func deleteModel(_ preset: ModelPreset) {
        guard !isLoadingModel else { return }
        guard !state.modelDownloading || state.downloadingModelID != preset.id else { return }
        let wasActive = (preset.id == state.activeModelID)
        guard Self.deletionAllowed(isActive: wasActive, canSwitchModel: canSwitchModel()) else {
            overlay.message(L10n.tr("overlay.finish_dictation"), autoHide: 1.8)
            return
        }
        ModelManager.shared.delete(preset)
        state.syncModelsFromManager()
        if wasActive {
            prepareModel()
        } else {
            onMenuRefresh()
        }
    }

    func addCustomModel(name: String, urlString: String) {
        state.lastError = nil
        do {
            let preset = try ModelManager.shared.addCustomModel(name: name, urlString: urlString)
            state.customModelName = ""
            state.customModelURL = ""
            state.syncModelsFromManager()
            if ModelManager.shared.isPresent(preset) {
                selectAndLoadModel(preset, notify: true)
            } else {
                downloadModel(preset)
            }
        } catch {
            state.lastError = error.localizedDescription
        }
    }

    func importLocalModel() {
        let panel = NSOpenPanel()
        panel.title = L10n.tr("model.import.title")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("model.import.prompt")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let ext = url.pathExtension.lowercased()
        guard ext == "gguf" || ext == "bin" else {
            state.lastError = L10n.tr("model.import.invalid_ext")
            return
        }

        do {
            let preset = try ModelManager.shared.importLocalModel(from: url)
            state.lastError = nil
            state.syncModelsFromManager()
            selectAndLoadModel(preset, notify: true)
        } catch {
            state.lastError = error.localizedDescription
        }
    }
}
