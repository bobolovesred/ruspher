import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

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
    private lazy var models = ModelCoordinator(
        state: state,
        engine: engine,
        overlay: overlay,
        canSwitchModel: { [weak self] in self?.phase == .idle },
        onMenuRefresh: { [weak self] in self?.refreshMenu() },
        onFirstRunReady: { [weak self] in self?.showFirstRunHintIfNeeded() }
    )

    private var statusItem: NSStatusItem?
    private var updateMenuItem: NSMenuItem?
    private var updateSeparatorItem: NSMenuItem?
    private var modelStatusItem: NSMenuItem?
    private var modelSubmenu: NSMenu?
    private var translateDictateItem: NSMenuItem?
    private var pasteLastItem: NSMenuItem?
    private var copyLastItem: NSMenuItem?
    private var translateLastItem: NSMenuItem?
    private var retranscribeLastItem: NSMenuItem?
    private var retranscribeSubmenu: NSMenu?
    private var transcribeFileItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var permissionTimer: Timer?
    private var previewTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    private struct LastAudioCapture {
        let samples16k: [Float]
        let duration: TimeInterval
        let appName: String
    }

    private var lastTranscript: String = ""
    private var lastOriginalTranscript: String = ""
    private var lastAudioCapture: LastAudioCapture?
    private var lastAudioExpiryWork: DispatchWorkItem?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private static let lastAudioRetentionSeconds: TimeInterval = 15 * 60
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
        setupMemoryPressureHandler()
        requestPermissions()
        startPermissionPolling()
        models.prepareModel()
        presentStartupWindow()
        handlePreviewIfNeeded()
        scheduleUpdateCheck()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleURL(url)
        }
    }

    private func handleURL(_ url: URL) {
        guard url.scheme?.lowercased() == "ruspher" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        Log.write("url action=\(action)")
        switch action {
        case "dictate", "toggle":
            toggleDictation()
        case "translate":
            toggleTranslateDictation()
        case "paste-last", "paste":
            pasteLastTranscript()
        case "history", "quick-history":
            toggleQuickHistory()
        case "settings":
            openSettings()
        case "stats":
            openStats()
        case "models":
            openModels()
        case "transcribe-file", "file":
            transcribeAudioFile()
        default:
            Log.write("url action ignored: \(action)")
        }
    }

    private func setupMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            self?.clearLastAudioCapture()
            Log.write("memory pressure: cleared cached audio clip")
        }
        source.resume()
        memoryPressureSource = source
    }

    private func retainLastAudioCapture(_ capture: LastAudioCapture) {
        lastAudioCapture = capture
        lastAudioExpiryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearLastAudioCapture()
        }
        lastAudioExpiryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lastAudioRetentionSeconds, execute: work)
    }

    private func clearLastAudioCapture() {
        lastAudioExpiryWork?.cancel()
        lastAudioExpiryWork = nil
        guard lastAudioCapture != nil else { return }
        lastAudioCapture = nil
        refreshMenu()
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
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()

        let updateItem = NSMenuItem(
            title: state.availableUpdate.map { L10n.tr("menu.update_available_version", $0.version) }
                ?? L10n.tr("menu.update_available"),
            action: #selector(openUpdatePage),
            keyEquivalent: ""
        )
        updateItem.image = menuSymbol("arrow.down.circle.fill")
        updateItem.target = self
        updateItem.isHidden = state.availableUpdate == nil
        menu.addItem(updateItem)
        updateMenuItem = updateItem

        let updateSep = NSMenuItem.separator()
        updateSep.isHidden = state.availableUpdate == nil
        menu.addItem(updateSep)
        updateSeparatorItem = updateSep

        let dictate = NSMenuItem(title: L10n.tr("menu.dictate"), action: #selector(toggleDictation), keyEquivalent: " ")
        dictate.keyEquivalentModifierMask = [.control, .option]
        dictate.image = menuSymbol("mic.fill")
        dictate.target = self
        menu.addItem(dictate)

        let translateItem = NSMenuItem(
            title: L10n.tr("menu.dictate_translate", state.translatorSettings.pairLabel),
            action: #selector(toggleTranslateDictation),
            keyEquivalent: "t"
        )
        translateItem.keyEquivalentModifierMask = [.control, .option]
        translateItem.image = menuSymbol("translate")
        translateItem.target = self
        menu.addItem(translateItem)
        translateDictateItem = translateItem

        let pasteLast = NSMenuItem(title: L10n.tr("menu.paste_last"), action: #selector(pasteLastTranscript), keyEquivalent: "v")
        pasteLast.keyEquivalentModifierMask = [.control, .option]
        pasteLast.image = menuSymbol("text.insert")
        pasteLast.target = self
        pasteLast.isEnabled = false
        menu.addItem(pasteLast)
        pasteLastItem = pasteLast

        let quickHistoryItem = NSMenuItem(title: L10n.tr("menu.quick_history"), action: #selector(toggleQuickHistory), keyEquivalent: "h")
        quickHistoryItem.keyEquivalentModifierMask = [.control, .option]
        quickHistoryItem.image = menuSymbol("bolt.fill")
        quickHistoryItem.target = self
        menu.addItem(quickHistoryItem)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: L10n.tr("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        settings.image = menuSymbol("slider.horizontal.3")
        settings.target = self
        menu.addItem(settings)

        let historyItem = NSMenuItem(title: L10n.tr("menu.history"), action: #selector(openHistory), keyEquivalent: "")
        historyItem.image = menuSymbol("clock.arrow.circlepath")
        historyItem.target = self
        menu.addItem(historyItem)

        let statsItem = NSMenuItem(title: L10n.tr("menu.stats"), action: #selector(openStats), keyEquivalent: "")
        statsItem.image = menuSymbol("chart.bar.xaxis")
        statsItem.target = self
        menu.addItem(statsItem)

        let copyLast = NSMenuItem(title: L10n.tr("menu.copy_last"), action: #selector(copyLastTranscript), keyEquivalent: "")
        copyLast.image = menuSymbol("doc.on.doc")
        copyLast.target = self
        copyLast.isEnabled = false
        menu.addItem(copyLast)
        copyLastItem = copyLast

        let translateLast = NSMenuItem(
            title: L10n.tr("menu.translate_last", state.translatorSettings.pairLabel),
            action: #selector(translateLastTranscript),
            keyEquivalent: ""
        )
        translateLast.image = menuSymbol("arrow.triangle.2.circlepath.circle")
        translateLast.target = self
        translateLast.isEnabled = false
        menu.addItem(translateLast)
        translateLastItem = translateLast

        let retranscribeItem = NSMenuItem(title: L10n.tr("menu.retranscribe_last"), action: nil, keyEquivalent: "")
        retranscribeItem.image = menuSymbol("waveform.badge.magnifyingglass")
        let retranscribeMenu = NSMenu()
        retranscribeItem.submenu = retranscribeMenu
        retranscribeItem.isEnabled = false
        menu.addItem(retranscribeItem)
        retranscribeLastItem = retranscribeItem
        retranscribeSubmenu = retranscribeMenu

        let transcribeFile = NSMenuItem(title: L10n.tr("menu.transcribe_file"), action: #selector(transcribeAudioFile), keyEquivalent: "")
        transcribeFile.image = menuSymbol("doc.badge.plus")
        transcribeFile.target = self
        menu.addItem(transcribeFile)
        transcribeFileItem = transcribeFile

        menu.addItem(.separator())

        let modelItem = NSMenuItem(title: L10n.tr("menu.model_not_loaded"), action: nil, keyEquivalent: "")
        modelItem.image = menuSymbol("cpu")
        let submenu = NSMenu()
        modelItem.submenu = submenu
        menu.addItem(modelItem)
        modelStatusItem = modelItem
        modelSubmenu = submenu

        menu.addItem(.separator())

        let quit = NSMenuItem(title: L10n.tr("menu.quit"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem?.menu = menu
        refreshMenu()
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

        state.$appLanguage
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildStatusMenu()
                self?.onboardingWindow?.title = L10n.tr("onboarding.window_title")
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
                self.overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.6)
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
        hotkey.onChordInterrupt = { [weak self] in
            guard let self, self.phase == .recording, self.cancelDictation() else { return }
            Log.write("hotkey chord interrupt (shortcut passed through)")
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
            self?.overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
        }
    }

    private func scheduleUpdateCheck() {
        guard !isPreviewing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            UpdateChecker.checkIfNeeded { outcome in
                guard let self, case .available(let info) = outcome else { return }
                self.state.availableUpdate = info
                self.updateMenuItem?.title = L10n.tr("menu.update_available_version", info.version)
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
            self.resetActiveRecordingUI()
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
                self.overlay.message(L10n.tr("overlay.no_mic"), autoHide: 3)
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
        alert.messageText = L10n.tr("alert.ax.title")
        alert.informativeText = L10n.tr("alert.ax.body")
        alert.addButton(withTitle: L10n.tr("alert.ax.open_settings"))
        alert.addButton(withTitle: L10n.tr("alert.ax.later"))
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
                self.overlay.message(L10n.tr("overlay.access_granted"), autoHide: 2.5)
            }
        }
    }

    // MARK: - Model

    private func showFirstRunHintIfNeeded() {
        let key = "didShowFirstRunHint"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.overlay.message(self.state.triggerKey.shortLabel, autoHide: 3.5)
        }
    }

    private func refreshMenu() {
        let active = state.activeModel
        modelStatusItem?.title = state.modelReady
            ? L10n.tr("menu.model_ready_named", active.name)
            : state.statusText
        modelStatusItem?.image = menuSymbol(state.modelReady ? "checkmark.circle" : "cpu")
        let hasLastText = !lastTranscript.isEmpty || !history.entries.isEmpty
        copyLastItem?.isEnabled = hasLastText
        pasteLastItem?.isEnabled = hasLastText
        translateDictateItem?.title = L10n.tr("menu.dictate_translate", state.translatorSettings.pairLabel)
        translateDictateItem?.isHidden = !state.translatorEnabled
        translateLastItem?.title = L10n.tr("menu.translate_last", state.translatorSettings.pairLabel)
        translateLastItem?.isHidden = !state.translatorEnabled
        translateLastItem?.isEnabled = state.translatorEnabled && phase == .idle && hasLastText

        let hasAudio = lastAudioCapture != nil
        retranscribeLastItem?.isEnabled = hasAudio && phase == .idle && !models.isLoadingModel && !state.modelDownloading
        transcribeFileItem?.isEnabled = state.modelReady && phase == .idle && !models.isLoadingModel && !state.modelDownloading
        if let retranscribeMenu = retranscribeSubmenu {
            retranscribeMenu.removeAllItems()
            if hasAudio {
                let installedModels = state.models.filter { ModelManager.shared.isPresent($0) }
                for preset in installedModels {
                    let isActive = preset.id == active.id && state.modelReady
                    let item = NSMenuItem(title: preset.name, action: #selector(retranscribeLastWithModel(_:)), keyEquivalent: "")
                    item.representedObject = preset.id
                    item.target = self
                    item.state = isActive ? .on : .off
                    item.isEnabled = phase == .idle && !models.isLoadingModel && !state.modelDownloading
                    retranscribeMenu.addItem(item)
                }
            } else {
                let empty = NSMenuItem(title: L10n.tr("menu.retranscribe_empty"), action: nil, keyEquivalent: "")
                empty.isEnabled = false
                retranscribeMenu.addItem(empty)
            }
        }

        guard let submenu = modelSubmenu else { return }
        submenu.removeAllItems()

        for preset in state.models {
            let downloaded = ModelManager.shared.isPresent(preset)
            let isActive = preset.id == active.id
            let title = downloaded ? preset.name : L10n.tr("menu.model_download_suffix", preset.name)
            let item = NSMenuItem(title: title, action: #selector(selectModelFromMenu(_:)), keyEquivalent: "")
            item.representedObject = preset.id
            item.target = self
            item.state = isActive ? .on : .off
            item.isEnabled = !models.isLoadingModel && !state.modelDownloading
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let manage = NSMenuItem(title: L10n.tr("menu.manage_models"), action: #selector(openModels), keyEquivalent: "")
        manage.image = menuSymbol("square.stack.3d.up")
        manage.target = self
        submenu.addItem(manage)
    }

    @objc private func selectModelFromMenu(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String,
              let preset = state.models.first(where: { $0.id == modelID }) else { return }
        if ModelManager.shared.isPresent(preset) {
            models.selectAndLoadModel(preset, notify: true)
        } else {
            state.settingsSection = .models
            showSettings()
            models.downloadModel(preset)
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
            overlay.message(L10n.tr("overlay.history_empty"), autoHide: 1.4)
            return
        }
        insertTextOrCopy(text)
    }

    private func insertTextOrCopy(_ text: String) {
        TextInserter.insertAsync(
            text,
            autoSpace: state.autoSpace,
            smartCase: state.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] inserted in
            guard let self else { return }
            Log.write("manual insert=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            if inserted {
                self.overlay.message(L10n.tr("overlay.inserted"), autoHide: 1.0)
            } else {
                TextInserter.copyToClipboard(text)
                self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.2)
            }
        }
    }

    @objc private func copyLastTranscript() {
        let text = !lastTranscript.isEmpty ? lastTranscript : (history.entries.first?.text ?? "")
        guard !text.isEmpty else { return }
        TextInserter.copyToClipboard(text)
        overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
    }

    @objc private func translateLastTranscript() {
        guard phase == .idle else { return }
        guard state.translatorEnabled else {
            overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.8)
            state.settingsSection = .translator
            showSettings()
            return
        }

        let sourceText: String
        if !lastOriginalTranscript.isEmpty {
            sourceText = lastOriginalTranscript
        } else if !lastTranscript.isEmpty {
            sourceText = lastTranscript
        } else if let latest = history.entries.first {
            sourceText = latest.originalText ?? latest.text
        } else {
            overlay.message(L10n.tr("overlay.history_empty"), autoHide: 1.4)
            return
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let settings = state.translatorSettings
        let duration = lastAudioCapture?.duration ?? history.entries.first?.duration ?? 0
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? recordingAppName

        phase = .transcribing
        refreshMenu()
        overlay.model.accentHex = TranslatorService.accentHex
        overlay.model.translationBadge = settings.pairLabel
        overlay.show(.transcribing, anchor: CaretLocator.caretRect())

        Task {
            do {
                let translated = try await TranslatorService.translate(trimmed, settings: settings)
                Log.write("translate last \(settings.pairLabel) backend=\(settings.backend.rawValue) chars=\(translated.count)")
                await MainActor.run {
                    self.recordingAppName = appName
                    self.finishInsertion(
                        text: translated,
                        duration: duration,
                        originalText: trimmed,
                        translationPair: settings.pairLabel,
                        warningMessage: nil
                    )
                }
            } catch {
                let nsError = error as NSError
                Log.write("translate last failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.refreshMenu()
                    let message = (error as? TranslatorError).map { _ in error.localizedDescription } ?? L10n.tr("overlay.translation_error")
                    self.overlay.message(message, autoHide: 2.8)
                }
            }
        }
    }

    @objc private func retranscribeLastWithModel(_ sender: NSMenuItem) {
        guard phase == .idle,
              let capture = lastAudioCapture,
              let modelID = sender.representedObject as? String,
              let preset = state.models.first(where: { $0.id == modelID }),
              ModelManager.shared.isPresent(preset) else { return }

        let runTranscription = { [weak self] in
            guard let self else { return }
            self.phase = .transcribing
            self.refreshMenu()
            self.overlay.model.accentHex = preset.accentHex
            self.overlay.model.translationBadge = nil
            self.overlay.show(.transcribing, anchor: CaretLocator.caretRect())

            self.engine.transcribe(capture.samples16k) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        self.phase = .idle
                        self.refreshMenu()
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
                        return
                    }
                    let prepared = self.state.applyReplacements(to: trimmed)
                    Log.write("retranscribed model=\(preset.name) chars=\(prepared.count)")
                    self.recordingAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? capture.appName
                    self.finishInsertion(
                        text: prepared,
                        duration: capture.duration,
                        originalText: nil,
                        translationPair: nil,
                        warningMessage: nil
                    )
                case .failure(let error):
                    Log.write("retranscribe failed model=\(preset.name) error=\(error.localizedDescription)")
                    self.phase = .idle
                    self.refreshMenu()
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
                }
            }
        }

        if preset.id == state.activeModelID && state.modelReady {
            runTranscription()
        } else {
            models.selectAndLoadModel(preset, notify: false) { [weak self] ok in
                guard ok else {
                    self?.refreshMenu()
                    return
                }
                runTranscription()
            }
        }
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
                overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.8)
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
                overlay.message(L10n.tr("overlay.no_model"), autoHide: 2)
                state.settingsSection = .models
                showSettings()
            } else if !engine.isReady {
                overlay.message(L10n.tr("common.loading"), autoHide: 1.6)
                models.loadModel(state.activeModel, notify: false)
            }
            return
        }

        guard state.axTrusted else {
            Log.write("begin blocked: no accessibility")
            overlay.message(L10n.tr("overlay.need_access"), autoHide: 2.5)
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
        let startToken = startedAt
        recorder.start(preferredDeviceUID: state.inputDeviceUID) { [weak self] started in
            guard let self else { return }
            if started, self.phase == .recording, self.recordingStartedAt == startToken {
                if shouldDuck { self.ducker.duck() }
                self.scheduleRecordingLimit()
                self.scheduleSilenceHint()
            } else if !started {
                self.hotkey.resetLock()
                if self.phase == .recording, self.recordingStartedAt == startToken {
                    self.resetActiveRecordingUI()
                    self.ducker.restore()
                    self.phase = .idle
                    if self.overlay.model.state == .recording {
                        self.overlay.hide()
                    }
                }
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
        recorder.stop { [weak self] capture in
            guard let self else { return }
            Log.write("stop recording samples16k=\(capture.samples16k.count) rate=\(Int(capture.sourceSampleRate)) duration=\(String(format: "%.1f", duration))")

            if let error = capture.error {
                Log.write("audio resample failed: \(error.localizedDescription)")
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.message(L10n.tr("overlay.mic_error"), autoHide: 2.2)
                return
            }

            // Ignore brief taps (< 250 ms), including the first tap of a double-tap.
            guard capture.durationSeconds > 0.25 else {
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                return
            }

            let samples = capture.samples16k
            guard samples.count > 1_600 else {
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                return
            }

            // Retain the most recent 16 kHz clip in memory for one-click retry / translation.
            self.retainLastAudioCapture(LastAudioCapture(
                samples16k: samples,
                duration: duration,
                appName: self.recordingAppName
            ))
            self.refreshMenu()

            self.haptic(.generic)
            if self.state.playSound { NSSound(named: "Tink")?.play() }
            self.overlay.show(.transcribing)

            self.engine.transcribe(samples) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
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
                                let nsError = error as NSError
                                Log.write("translation failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                                await MainActor.run {
                                    let shortError = (error as? TranslatorError).map { _ in error.localizedDescription } ?? L10n.tr("overlay.translation_error")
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
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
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
        lastOriginalTranscript = originalText ?? final
        history.add(
            text: final,
            appName: recordingAppName,
            duration: duration,
            originalText: originalText,
            translationPair: translationPair
        )
        refreshMenu()
        overlay.model.translationBadge = nil

        TextInserter.insertAsync(
            final,
            autoSpace: state.autoSpace,
            smartCase: state.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] inserted in
            guard let self else { return }
            Log.write("inserted=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            if !inserted {
                TextInserter.copyToClipboard(final)
                self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.5)
                self.phase = .idle
                self.refreshMenu()
                return
            }

            self.phase = .idle
            self.refreshMenu()
            if let warningMessage {
                self.overlay.message(warningMessage, autoHide: 3.0)
            } else if self.hitRecordingLimit {
                let minutes = Int(AudioRecorder.maxRecordingSeconds / 60)
                self.overlay.message(L10n.tr("overlay.limit_reached", minutes), autoHide: 2.5)
            } else {
                self.overlay.hide()
            }
        }
    }

    private func resetActiveRecordingUI() {
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        overlay.model.translationBadge = nil
        dictationTranslateMode = false
    }

    @objc private func transcribeAudioFile() {
        guard phase == .idle else {
            overlay.message(L10n.tr("overlay.finish_dictation"), autoHide: 1.8)
            return
        }
        guard state.modelReady else {
            overlay.message(L10n.tr("overlay.no_model"), autoHide: 2.0)
            state.settingsSection = .models
            showSettings()
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let fileURL = panel.url else { return }

        phase = .transcribing
        refreshMenu()
        overlay.model.accentHex = state.activeModel.accentHex
        overlay.model.translationBadge = nil
        overlay.show(.transcribing, anchor: nil)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let samples = try AudioFile.load(url: fileURL)
                let audioDuration = Double(samples.count) / AudioResampler.targetSampleRate
                guard !samples.isEmpty else {
                    DispatchQueue.main.async {
                        self.phase = .idle
                        self.refreshMenu()
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.8)
                    }
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.engine.transcribe(samples) { [weak self] result in
                        guard let self else { return }
                        self.phase = .idle
                        switch result {
                        case .success(let text):
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else {
                                self.refreshMenu()
                                self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.6)
                                return
                            }
                            let prepared = self.state.applyReplacements(to: trimmed)
                            self.lastTranscript = prepared
                            self.lastOriginalTranscript = prepared
                            self.history.add(
                                text: prepared,
                                appName: fileURL.lastPathComponent,
                                duration: audioDuration
                            )
                            TextInserter.copyToClipboard(prepared)
                            self.refreshMenu()
                            self.overlay.message(L10n.tr("overlay.file_transcribed_copied"), autoHide: 2.4)
                            Log.write("file transcribed name=\(fileURL.lastPathComponent) duration=\(String(format: "%.1f", audioDuration))s chars=\(prepared.count)")
                        case .failure(let error):
                            Log.write("file transcription failed: \(error.localizedDescription)")
                            self.refreshMenu()
                            self.overlay.message(L10n.tr("overlay.file_transcribe_error"), autoHide: 2.5)
                        }
                    }
                }
            } catch {
                Log.write("audio file load failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.phase = .idle
                    self.refreshMenu()
                    self.overlay.message(L10n.tr("overlay.file_transcribe_error"), autoHide: 2.5)
                }
            }
        }
    }

    @discardableResult
    private func cancelDictation() -> Bool {
        guard phase == .recording else { return false }
        resetActiveRecordingUI()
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
        history.flush()
        ducker.restoreSync()
    }

    @objc private func quit() {
        history.flush()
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
                onSelectModel: { [weak self] preset in self?.models.selectAndLoadModel(preset, notify: true) },
                onDownloadModel: { [weak self] preset in self?.models.downloadModel(preset) },
                onCancelDownload: { [weak self] in self?.models.cancelDownload() },
                onDeleteModel: { [weak self] preset in self?.models.deleteModel(preset) },
                onAddCustomModel: { [weak self] name, url in self?.models.addCustomModel(name: name, urlString: url) },
                onImportLocalModel: { [weak self] in self?.models.importLocalModel() },
                onReload: { [weak self] in
                    guard let self else { return }
                    self.models.loadModel(self.state.activeModel, notify: true)
                },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onToggleLaunchAtLogin: { [weak self] enabled in
                    guard let self else { return }
                    let changed = LaunchAtLogin.set(enabled)
                    self.state.launchAtLogin = LaunchAtLogin.isEnabled
                    if !changed {
                        self.state.lastError = L10n.tr("general.behavior.launch_error")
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
                onDownload: { [weak self] in self?.models.downloadModel() },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onFinish: { [weak self] in self?.finishOnboarding() }
            )

            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = L10n.tr("onboarding.window_title")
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
            overlay.message(L10n.tr("overlay.access_granted"), autoHide: 1.2)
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
