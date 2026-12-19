import AppKit
import AVFoundation
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = AppState()
    private let history = HistoryStore()
    private let recorder = AudioRecorder()
    private let ducker = AudioDucker()
    private let engine = TranscriptionEngine()
    private let overlay = OverlayController()
    private let hotkey = HotkeyMonitor()
    private let globalHotkey = GlobalHotkey()
    private lazy var quickHistory = QuickHistoryController(history: history)

    private var statusItem: NSStatusItem?
    private var updateMenuItem: NSMenuItem?
    private var updateSeparatorItem: NSMenuItem?
    private var modelStatusItem: NSMenuItem?
    private var modelSubmenu: NSMenu?
    private var translateDictateItem: NSMenuItem?
    private var pasteLastItem: NSMenuItem?
    private var copyLastItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var permissionTimer: Timer?
    private var previewTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    private var lastTranscript: String = ""
    private var isLoadingModel = false
    private var recordingAppName = "—"
    private var recordingStartedAt: Date?
    private var recordingLimitWork: DispatchWorkItem?
    private var silenceHintWork: DispatchWorkItem?
    private var heardVoiceInRecording = false
    private var hitRecordingLimit = false
    private var dictationTranslateMode = false

    private enum Phase { case idle, recording, transcribing }
    private var phase: Phase = .idle

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("launch axTrusted=\(TextInserter.isAccessibilityTrusted()) modelPresent=\(ModelManager.shared.isModelPresent)")
        state.axTrusted = TextInserter.isAccessibilityTrusted()

        overlay.setup()
        overlay.onStateChange = { [weak self] state in
            self?.updateStatusIcon(state)
        }

        setupStatusItem()
        setupQuickHistory()
        setupHotkey()
        setupRecorder()
        requestPermissions()
        startPermissionPolling()
        prepareModel()
        presentStartupWindow()
        handlePreviewIfNeeded()
        scheduleUpdateCheck()
    }

    private var isPreviewing: Bool {
        CommandLine.arguments.contains("--preview")
    }

    private func presentStartupWindow() {
        guard !isPreviewing else { return }

        let completed = UserDefaults.standard.bool(forKey: "didCompleteOnboarding")
        if !completed {
            if ModelManager.shared.isModelPresent && state.axTrusted {
                UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
            } else {
                showOnboarding()
            }
        } else if !ModelManager.shared.isModelPresent {
            showSettings()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window == onboardingWindow {
            UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
            onboardingWindow = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        item.button?.image = image

        let menu = NSMenu()

        let updateItem = NSMenuItem(title: "Доступно обновление…", action: #selector(openUpdatePage), keyEquivalent: "")
        updateItem.image = menuSymbol("arrow.down.circle.fill")
        updateItem.target = self
        updateItem.isHidden = true
        menu.addItem(updateItem)
        updateMenuItem = updateItem

        let updateSep = NSMenuItem.separator()
        updateSep.isHidden = true
        menu.addItem(updateSep)
        updateSeparatorItem = updateSep

        let dictate = NSMenuItem(title: "Диктовать", action: #selector(toggleDictation), keyEquivalent: " ")
        dictate.keyEquivalentModifierMask = [.control, .option]
        dictate.image = menuSymbol("mic.fill")
        dictate.target = self
        menu.addItem(dictate)

        let translateItem = NSMenuItem(
            title: "Диктовать с переводом (\(state.translatorSettings.pairLabel))",
            action: #selector(toggleTranslateDictation),
            keyEquivalent: "t"
        )
        translateItem.keyEquivalentModifierMask = [.control, .option]
        translateItem.image = menuSymbol("translate")
        translateItem.target = self
        menu.addItem(translateItem)
        translateDictateItem = translateItem

        let pasteLast = NSMenuItem(title: "Вставить последнюю диктовку", action: #selector(pasteLastTranscript), keyEquivalent: "v")
        pasteLast.keyEquivalentModifierMask = [.control, .option]
        pasteLast.image = menuSymbol("text.insert")
        pasteLast.target = self
        pasteLast.isEnabled = false
        menu.addItem(pasteLast)
        pasteLastItem = pasteLast

        let quickHistoryItem = NSMenuItem(title: "Быстрая история…", action: #selector(toggleQuickHistory), keyEquivalent: "h")
        quickHistoryItem.keyEquivalentModifierMask = [.control, .option]
        quickHistoryItem.image = menuSymbol("bolt.fill")
        quickHistoryItem.target = self
        menu.addItem(quickHistoryItem)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Настройки…", action: #selector(openSettings), keyEquivalent: ",")
        settings.image = menuSymbol("slider.horizontal.3")
        settings.target = self
        menu.addItem(settings)

        let historyItem = NSMenuItem(title: "История…", action: #selector(openHistory), keyEquivalent: "")
        historyItem.image = menuSymbol("clock.arrow.circlepath")
        historyItem.target = self
        menu.addItem(historyItem)

        let statsItem = NSMenuItem(title: "Статистика…", action: #selector(openStats), keyEquivalent: "")
        statsItem.image = menuSymbol("chart.bar.xaxis")
        statsItem.target = self
        menu.addItem(statsItem)

        let copyLast = NSMenuItem(title: "Скопировать последнюю диктовку", action: #selector(copyLastTranscript), keyEquivalent: "")
        copyLast.image = menuSymbol("doc.on.doc")
        copyLast.target = self
        copyLast.isEnabled = false
        menu.addItem(copyLast)
        copyLastItem = copyLast

        menu.addItem(.separator())

        let modelItem = NSMenuItem(title: "Модель не загружена", action: nil, keyEquivalent: "")
        modelItem.image = menuSymbol("cpu")
        let submenu = NSMenu()
        modelItem.submenu = submenu
        menu.addItem(modelItem)
        modelStatusItem = modelItem
        modelSubmenu = submenu

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Выход", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    private func menuSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    private func updateStatusIcon(_ overlayState: OverlayState) {
        let symbol: String
        switch overlayState {
        case .recording: symbol = "mic.fill"
        case .transcribing: symbol = "hourglass"
        case .message: symbol = "waveform"
        case .hidden: symbol = "waveform"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    private func setupHotkey() {
        // Design previews must not steal the global hotkey from the real app.
        if isPreviewing { return }

        hotkey.triggerKey = state.triggerKey
        state.$triggerKey
            .dropFirst()
            .sink { [weak self] key in
                self?.hotkey.triggerKey = key
                Log.write("trigger key changed to \(key.rawValue)")
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(state.$translatorEnabled, state.$translatorSourceLang, state.$translatorTargetLang)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.refreshMenu()
            }
            .store(in: &cancellables)

        hotkey.onPress = { [weak self] in
            Log.write("hotkey press")
            self?.beginDictation(translate: false)
        }
        hotkey.onTranslatePress = { [weak self] in
            guard let self else { return }
            Log.write("hotkey press [translate]")
            if self.state.translatorEnabled {
                self.beginDictation(translate: true)
            } else {
                self.beginDictation(translate: false)
            }
        }
        hotkey.onUpgradeToTranslate = { [weak self] in
            guard let self, self.phase == .recording, !self.dictationTranslateMode, self.state.translatorEnabled else { return }
            self.dictationTranslateMode = true
            self.overlay.model.accentHex = TranslatorService.accentHex
            self.overlay.model.translationBadge = self.state.translatorSettings.pairLabel
            self.haptic(.levelChange)
            Log.write("upgraded active recording to [translate \(self.state.translatorSettings.pairLabel)]")
        }
        hotkey.onRelease = { [weak self] in
            Log.write("hotkey release")
            self?.endDictation()
        }
        hotkey.onHandsFreeLock = { [weak self] in
            guard let self, self.phase == .recording else { return }
            Log.write("hotkey hands-free lock")
            self.overlay.model.handsFree = true
            self.overlay.model.recordingStartedAt = self.recordingStartedAt ?? Date()
            self.haptic(.levelChange)
        }
        hotkey.onCancel = { [weak self] in
            guard let self, self.cancelDictation() else { return false }
            Log.write("hotkey cancel")
            return true
        }
        hotkey.start()

        globalHotkey.onTrigger = { [weak self] in
            Log.write("global hotkey ⌃⌥Space")
            self?.toggleDictation()
        }
        globalHotkey.setHandler(id: GlobalHotkey.pasteLastID) { [weak self] in
            Log.write("global hotkey ⌃⌥V")
            self?.pasteLastTranscript()
        }
        globalHotkey.setHandler(id: GlobalHotkey.quickHistoryID) { [weak self] in
            Log.write("global hotkey ⌃⌥H")
            self?.toggleQuickHistory()
        }
        globalHotkey.setHandler(id: GlobalHotkey.translateDictationID) { [weak self] in
            Log.write("global hotkey ⌃⌥T")
            self?.toggleTranslateDictation()
        }
        globalHotkey.register()
    }

    private func setupQuickHistory() {
        quickHistory.onInsert = { [weak self] text in
            guard let self else { return }
            self.insertTextOrCopy(text)
        }
        quickHistory.onCopy = { [weak self] text in
            TextInserter.copyToClipboard(text)
            self?.overlay.message("Скопировано", autoHide: 1.2)
        }
    }

    private func scheduleUpdateCheck() {
        guard !isPreviewing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            UpdateChecker.checkIfNeeded { outcome in
                guard let self, case .available(let info) = outcome else { return }
                self.state.availableUpdate = info
                self.updateMenuItem?.title = "Доступно обновление v\(info.version)…"
                self.updateMenuItem?.isHidden = false
                self.updateSeparatorItem?.isHidden = false
            }
        }
    }

    private func setupRecorder() {
        recorder.onLevel = { [weak self] level in
            guard let self, self.phase == .recording else { return }
            self.overlay.model.pushLevel(level)
            if level > 0.04 {
                self.heardVoiceInRecording = true
                if self.overlay.model.micSilentWarning {
                    self.overlay.model.micSilentWarning = false
                }
            }
        }
        recorder.onError = { [weak self] message in
            guard let self else { return }
            self.recordingLimitWork?.cancel()
            self.recordingLimitWork = nil
            self.silenceHintWork?.cancel()
            self.silenceHintWork = nil
            self.overlay.model.micSilentWarning = false
            self.overlay.model.handsFree = false
            self.overlay.model.recordingStartedAt = nil
            self.overlay.model.translationBadge = nil
            self.dictationTranslateMode = false
            self.ducker.restore()
            self.hotkey.resetLock()
            self.phase = .idle
            self.overlay.message(message, autoHide: 2.5)
        }
    }

    private func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            guard !granted else { return }
            DispatchQueue.main.async {
                self.overlay.message("Нет микрофона", autoHide: 3)
            }
        }

        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if !trusted, UserDefaults.standard.bool(forKey: "didCompleteOnboarding"), !isPreviewing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showSettings()
                self?.promptAccessibility()
            }
        }
    }

    private func promptAccessibility() {
        let alert = NSAlert()
        alert.messageText = "Ruspher нужен Универсальный доступ"
        alert.informativeText = """
        Без этого не работают глобальный хоткей (правый ⌥) и вставка текста в другие приложения.

        1. Откройте System Settings → Privacy & Security → Accessibility
        2. Включите Ruspher (или добавьте через «+»)
        3. Полностью закройте и снова откройте Ruspher
        """
        alert.addButton(withTitle: "Открыть настройки")
        alert.addButton(withTitle: "Позже")
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let trusted = TextInserter.isAccessibilityTrusted()
            guard trusted != self.state.axTrusted else { return }
            self.state.axTrusted = trusted
            Log.write("axTrusted changed to \(trusted)")
            if trusted {
                self.hotkey.stop()
                self.hotkey.start()
                self.overlay.message("Доступ выдан", autoHide: 2.5)
            }
        }
    }

    // MARK: - Model

    private func prepareModel() {
        state.syncModelsFromManager()
        let active = ModelManager.shared.activeModel
        guard ModelManager.shared.isPresent(active) else {
            state.modelReady = false
            state.statusText = "Модель не скачана"
            refreshMenu()
            return
        }
        loadModel(active, notify: false)
    }

    private func selectAndLoadModel(_ preset: ModelPreset, notify: Bool) {
        guard phase == .idle else {
            overlay.message("Закончите диктовку", autoHide: 1.8)
            return
        }
        guard !isLoadingModel else {
            overlay.message("Модель загружается", autoHide: 1.8)
            return
        }
        ModelManager.shared.activeModelID = preset.id
        state.syncModelsFromManager()

        guard ModelManager.shared.isPresent(preset) else {
            state.modelReady = false
            state.statusText = "Модель не скачана"
            refreshMenu()
            return
        }
        loadModel(preset, notify: notify)
    }

    private func loadModel(_ preset: ModelPreset, notify: Bool) {
        guard !isLoadingModel else { return }
        isLoadingModel = true
        state.modelLoading = true
        state.lastError = nil
        state.statusText = "Загружаю \(preset.name)…"
        state.modelReady = false
        refreshMenu()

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
                self.state.statusText = "Модель готова"
                self.overlay.model.accentHex = preset.accentHex
                self.refreshMenu()
                if notify {
                    self.overlay.message("\(preset.name) готова", autoHide: 1.6)
                } else {
                    self.showFirstRunHintIfNeeded()
                }
            case .failure(let error):
                Log.write("model load failed name=\(preset.name) error=\(error)")
                self.state.modelReady = false
                self.state.loadedArch = nil
                self.state.statusText = "Ошибка загрузки модели"
                self.state.lastError = "\(preset.name): \(error.localizedDescription)"
                self.refreshMenu()
                self.overlay.message("Ошибка модели", autoHide: 2.5)
            }
        }
    }

    private func showFirstRunHintIfNeeded() {
        let key = "didShowFirstRunHint"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.overlay.message(self.state.triggerKey.shortLabel, autoHide: 3.5)
        }
    }

    private func downloadModel(_ preset: ModelPreset? = nil) {
        let target = preset ?? state.activeModel
        guard !state.modelDownloading else { return }
        state.modelDownloading = true
        state.downloadingModelID = target.id
        state.downloadProgress = 0
        state.lastError = nil
        if target.id == state.activeModelID {
            state.statusText = "Скачиваю \(target.name)…"
        }
        refreshMenu()

        ModelManager.shared.onProgress = { [weak self] modelID, progress in
            guard let self, self.state.downloadingModelID == modelID else { return }
            self.state.downloadProgress = progress
        }
        ModelManager.shared.onFinish = { [weak self] modelID, result in
            guard let self else { return }
            self.state.modelDownloading = false
            self.state.downloadingModelID = nil
            self.state.syncModelsFromManager()
            let finished = self.state.models.first(where: { $0.id == modelID }) ?? target

            switch result {
            case .success:
                self.selectAndLoadModel(finished, notify: true)
            case .failure(let error):
                if (error as NSError).code == NSURLErrorCancelled {
                    self.state.statusText = self.state.modelReady ? "Модель готова" : "Загрузка отменена"
                } else {
                    if finished.id == self.state.activeModelID {
                        self.state.statusText = "Ошибка скачивания"
                    }
                    self.state.lastError = error.localizedDescription
                }
                self.refreshMenu()
            }
        }

        ModelManager.shared.download(model: target)
    }

    private func cancelDownload() {
        ModelManager.shared.cancel()
        state.modelDownloading = false
        state.downloadingModelID = nil
        state.downloadProgress = 0
        state.statusText = state.modelReady ? "Модель готова" : "Загрузка отменена"
        refreshMenu()
    }

    private func deleteModel(_ preset: ModelPreset) {
        guard !isLoadingModel else { return }
        guard !state.modelDownloading || state.downloadingModelID != preset.id else { return }
        let wasActive = (preset.id == state.activeModelID)
        ModelManager.shared.delete(preset)
        state.syncModelsFromManager()
        if wasActive {
            prepareModel()
        } else {
            refreshMenu()
        }
    }

    private func addCustomModel(name: String, urlString: String) {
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

    private func importLocalModel() {
        let panel = NSOpenPanel()
        panel.title = "Выберите файл модели (.gguf или .bin)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Выбрать"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let ext = url.pathExtension.lowercased()
        guard ext == "gguf" || ext == "bin" else {
            state.lastError = "Поддерживаются файлы .gguf и .bin"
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

    private func refreshMenu() {
        let active = state.activeModel
        modelStatusItem?.title = state.modelReady
            ? "\(active.name) · готова"
            : state.statusText
        modelStatusItem?.image = menuSymbol(state.modelReady ? "checkmark.circle" : "cpu")
        copyLastItem?.isEnabled = !lastTranscript.isEmpty || !history.entries.isEmpty
        pasteLastItem?.isEnabled = !lastTranscript.isEmpty || !history.entries.isEmpty
        translateDictateItem?.title = "Диктовать с переводом (\(state.translatorSettings.pairLabel))"
        translateDictateItem?.isHidden = !state.translatorEnabled

        guard let submenu = modelSubmenu else { return }
        submenu.removeAllItems()

        for preset in state.models {
            let downloaded = ModelManager.shared.isPresent(preset)
            let isActive = preset.id == active.id
            let title = downloaded ? preset.name : "\(preset.name) (скачать)"
            let item = NSMenuItem(title: title, action: #selector(selectModelFromMenu(_:)), keyEquivalent: "")
            item.representedObject = preset.id
            item.target = self
            item.state = isActive ? .on : .off
            item.isEnabled = !isLoadingModel && !state.modelDownloading
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let manage = NSMenuItem(title: "Управление моделями…", action: #selector(openModels), keyEquivalent: "")
        manage.image = menuSymbol("square.stack.3d.up")
        manage.target = self
        submenu.addItem(manage)
    }

    @objc private func selectModelFromMenu(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String,
              let preset = state.models.first(where: { $0.id == modelID }) else { return }
        if ModelManager.shared.isPresent(preset) {
            selectAndLoadModel(preset, notify: true)
        } else {
            state.settingsSection = .models
            showSettings()
            downloadModel(preset)
        }
    }

    @objc private func openUpdatePage() {
        guard let url = state.availableUpdate?.releaseURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleQuickHistory() {
        guard phase == .idle else { return }
        quickHistory.toggle()
    }

    @objc private func pasteLastTranscript() {
        guard phase == .idle else { return }
        let text = !lastTranscript.isEmpty ? lastTranscript : (history.entries.first?.text ?? "")
        guard !text.isEmpty else {
            overlay.message("История пуста", autoHide: 1.4)
            return
        }
        insertTextOrCopy(text)
    }

    private func insertTextOrCopy(_ text: String) {
        let inserted = TextInserter.insert(
            text,
            autoSpace: state.autoSpace,
            smartCase: state.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        )
        Log.write("manual insert=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
        if inserted {
            overlay.message("Вставлено", autoHide: 1.0)
        } else {
            TextInserter.copyToClipboard(text)
            overlay.message("Текст в буфере", autoHide: 2.2)
        }
    }

    @objc private func copyLastTranscript() {
        let text = !lastTranscript.isEmpty ? lastTranscript : (history.entries.first?.text ?? "")
        guard !text.isEmpty else { return }
        TextInserter.copyToClipboard(text)
        overlay.message("Скопировано", autoHide: 1.2)
    }

    // MARK: - Dictation

    @objc private func toggleDictation() {
        switch phase {
        case .idle:
            beginDictation(translate: false)
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    @objc private func toggleTranslateDictation() {
        switch phase {
        case .idle:
            guard state.translatorEnabled else {
                overlay.message("Переводчик выключен", autoHide: 1.8)
                state.settingsSection = .translator
                showSettings()
                return
            }
            beginDictation(translate: true)
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    private func beginDictation(translate: Bool = false) {
        guard phase == .idle else { return }

        guard state.modelReady else {
            Log.write("begin blocked: modelReady=false modelPresent=\(ModelManager.shared.isModelPresent) engineReady=\(engine.isReady)")
            if !ModelManager.shared.isModelPresent {
                overlay.message("Нет модели", autoHide: 2)
                state.settingsSection = .models
                showSettings()
            } else if !engine.isReady {
                overlay.message("Загрузка…", autoHide: 1.6)
                loadModel(state.activeModel, notify: false)
            }
            return
        }

        guard state.axTrusted else {
            Log.write("begin blocked: no accessibility")
            overlay.message("Нужен доступ", autoHide: 2.5)
            showSettings()
            return
        }

        dictationTranslateMode = translate
        Log.write("begin recording\(translate ? " [translate \(state.translatorSettings.pairLabel)]" : "")")
        if quickHistory.isVisible {
            quickHistory.hide(restoreFocus: false)
        }
        phase = .recording
        recordingAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "—"
        let startedAt = Date()
        recordingStartedAt = startedAt
        hitRecordingLimit = false

        haptic(.alignment)
        if state.playSound { NSSound(named: "Pop")?.play() }

        overlay.model.accentHex = translate ? TranslatorService.accentHex : state.activeModel.accentHex
        overlay.model.translationBadge = translate ? state.translatorSettings.pairLabel : nil
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = startedAt
        heardVoiceInRecording = false
        overlay.show(.recording, anchor: CaretLocator.caretRect())

        let shouldDuck = state.duckAudio
        recorder.start(preferredDeviceUID: state.inputDeviceUID) { [weak self] started in
            guard let self else { return }
            if started, self.phase == .recording {
                if shouldDuck { self.ducker.duck() }
                self.scheduleRecordingLimit()
                self.scheduleSilenceHint()
            } else if !started {
                self.hotkey.resetLock()
            }
        }
    }

    private func scheduleSilenceHint() {
        silenceHintWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .recording, !self.heardVoiceInRecording else { return }
            Log.write("mic silence hint shown")
            self.overlay.model.micSilentWarning = true
        }
        silenceHintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func scheduleRecordingLimit() {
        recordingLimitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .recording else { return }
            Log.write("recording limit reached (\(Int(AudioRecorder.maxRecordingSeconds)) s)")
            self.hitRecordingLimit = true
            self.endDictation()
        }
        recordingLimitWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AudioRecorder.maxRecordingSeconds,
            execute: work
        )
    }

    private func endDictation() {
        guard phase == .recording else { return }
        phase = .transcribing
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        let shouldTranslate = dictationTranslateMode
        let translationSettings = state.translatorSettings
        dictationTranslateMode = false

        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        if !shouldTranslate {
            overlay.model.translationBadge = nil
        }
        hotkey.resetLock()
        ducker.restore()

        let duration = Date().timeIntervalSince(recordingStartedAt ?? Date())
        recorder.stopRaw { [weak self] capture in
            guard let self else { return }
            Log.write("stop recording rawSamples=\(capture.samples.count) rate=\(Int(capture.sampleRate)) duration=\(String(format: "%.1f", duration))")

            // Ignore brief taps (< 250 ms), including the first tap of a double-tap.
            guard capture.durationSeconds > 0.25 else {
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                return
            }

            self.haptic(.generic)
            if self.state.playSound { NSSound(named: "Tink")?.play() }
            self.overlay.show(.transcribing)

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let samples = AudioRecorder.resampleTo16kHz(capture)
                guard let self else { return }
                guard samples.count > 1_600 else {
                    DispatchQueue.main.async {
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.overlay.hide()
                    }
                    return
                }

                self.engine.transcribe(samples) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let text):
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            self.phase = .idle
                            self.overlay.model.translationBadge = nil
                            self.overlay.message("Тишина", autoHide: 1.4)
                            return
                        }
                        let prepared = self.state.applyReplacements(to: trimmed)
                        Log.write("transcribed chars=\(prepared.count)")

                        if shouldTranslate {
                            Task {
                                do {
                                    let translated = try await TranslatorService.translate(prepared, settings: translationSettings)
                                    Log.write("translated \(translationSettings.pairLabel) backend=\(translationSettings.backend.rawValue) chars=\(translated.count)")
                                    await MainActor.run {
                                        self.finishInsertion(
                                            text: translated,
                                            duration: duration,
                                            originalText: prepared,
                                            translationPair: translationSettings.pairLabel,
                                            warningMessage: nil
                                        )
                                    }
                                } catch {
                                    Log.write("translation failed: \(error.localizedDescription)")
                                    await MainActor.run {
                                        let shortError = (error as? TranslatorError).map { _ in error.localizedDescription } ?? "Ошибка перевода"
                                        self.finishInsertion(
                                            text: prepared,
                                            duration: duration,
                                            originalText: nil,
                                            translationPair: nil,
                                            warningMessage: shortError
                                        )
                                    }
                                }
                            }
                        } else {
                            self.finishInsertion(
                                text: prepared,
                                duration: duration,
                                originalText: nil,
                                translationPair: nil,
                                warningMessage: nil
                            )
                        }
                    case .failure(let error):
                        print("Ruspher: transcription failed: \(error)")
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.overlay.message("Ошибка", autoHide: 2.2)
                    }
                }
            }
        }
    }

    private func finishInsertion(
        text final: String,
        duration: TimeInterval,
        originalText: String?,
        translationPair: String?,
        warningMessage: String?
    ) {
        lastTranscript = final
        history.add(
            text: final,
            appName: recordingAppName,
            duration: duration,
            originalText: originalText,
            translationPair: translationPair
        )
        refreshMenu()
        overlay.model.translationBadge = nil

        let inserted = TextInserter.insert(
            final,
            autoSpace: state.autoSpace,
            smartCase: state.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        )
        Log.write("inserted=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
        if !inserted {
            TextInserter.copyToClipboard(final)
            overlay.message("Текст в буфере", autoHide: 2.5)
            phase = .idle
            return
        }

        phase = .idle
        if let warningMessage {
            overlay.message(warningMessage, autoHide: 3.0)
        } else if hitRecordingLimit {
            let minutes = Int(AudioRecorder.maxRecordingSeconds / 60)
            overlay.message("Лимит записи \(minutes) мин", autoHide: 2.5)
        } else {
            overlay.hide()
        }
    }

    @discardableResult
    private func cancelDictation() -> Bool {
        guard phase == .recording else { return false }
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        overlay.model.translationBadge = nil
        dictationTranslateMode = false
        hitRecordingLimit = false
        hotkey.resetLock()
        ducker.restore()
        recorder.cancel()
        overlay.hide()
        phase = .idle
        return true
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    // MARK: - UI actions

    @objc private func openSettings() {
        state.settingsSection = .general
        showSettings()
    }

    @objc private func openHistory() {
        state.settingsSection = .history
        showSettings()
    }

    @objc private func openStats() {
        state.settingsSection = .stats
        showSettings()
    }

    @objc private func openModels() {
        state.settingsSection = .models
        showSettings()
    }

    func applicationWillTerminate(_ notification: Notification) {
        ducker.restoreSync()
    }

    @objc private func quit() {
        ducker.restoreSync()
        // ggml's Metal teardown asserts in static destructors; exit directly.
        Log.flush()
        fflush(stdout)
        _exit(0)
    }

    private func showSettings() {
        state.refreshInputDevices()
        if settingsWindow == nil {
            let view = SettingsRootView(
                state: state,
                history: history,
                onSelectModel: { [weak self] preset in self?.selectAndLoadModel(preset, notify: true) },
                onDownloadModel: { [weak self] preset in self?.downloadModel(preset) },
                onCancelDownload: { [weak self] in self?.cancelDownload() },
                onDeleteModel: { [weak self] preset in self?.deleteModel(preset) },
                onAddCustomModel: { [weak self] name, url in self?.addCustomModel(name: name, urlString: url) },
                onImportLocalModel: { [weak self] in self?.importLocalModel() },
                onReload: { [weak self] in
                    guard let self else { return }
                    self.loadModel(self.state.activeModel, notify: true)
                },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onToggleLaunchAtLogin: { [weak self] enabled in
                    guard let self else { return }
                    let changed = LaunchAtLogin.set(enabled)
                    self.state.launchAtLogin = LaunchAtLogin.isEnabled
                    if !changed {
                        self.state.lastError = "Не удалось изменить автозапуск. Попробуйте перенести Ruspher в /Applications."
                    }
                }
            )

            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Ruspher"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isMovableByWindowBackground = true
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 820, height: 600))
            window.contentMinSize = NSSize(width: 700, height: 500)
            window.center()
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(
                state: state,
                onDownload: { [weak self] in self?.downloadModel() },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onFinish: { [weak self] in self?.finishOnboarding() }
            )

            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Добро пожаловать в Ruspher"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 620, height: 560))
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            onboardingWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
        onboardingWindow?.close()
        onboardingWindow = nil

        if !ModelManager.shared.isModelPresent {
            showSettings()
        } else if !state.axTrusted {
            checkPermissions()
        } else {
            overlay.message(state.triggerKey.shortLabel, autoHide: 3)
        }
    }

    private func checkPermissions() {
        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if trusted {
            overlay.message("Доступ есть", autoHide: 1.2)
            return
        }
        promptAccessibility()
    }

    // MARK: - Preview (design tool)

    private func handlePreviewIfNeeded() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--preview"), index + 1 < arguments.count else { return }
        let mode = arguments[index + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.runPreview(mode)
        }
    }

    private func runPreview(_ mode: String) {
        switch mode {
        case "recording":
            overlay.show(.recording)
            previewTimer?.invalidate()
            previewTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                let t = Date().timeIntervalSinceReferenceDate
                let level = Float(0.18 + 0.75 * abs(sin(t * 3.1) * cos(t * 1.7)))
                self?.overlay.model.pushLevel(level)
            }
        case "transcribing":
            overlay.show(.transcribing)
        case "message":
            overlay.message("Пример сообщения", autoHide: 30)
        case "settings":
            showSettings()
        case "models":
            state.settingsSection = .models
            showSettings()
        case "onboarding":
            showOnboarding()
        default:
            break
        }
    }
}
