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
    private lazy var scratchpad = ScratchpadController()
    private lazy var models: ModelCoordinator = ModelCoordinator(
        state: state,
        engine: engine,
        overlay: overlay,
        canSwitchModel: { [weak self] in self?.dictation.phase == .idle },
        onMenuRefresh: { [weak self] in self?.refreshMenu() },
        onFirstRunReady: { [weak self] in self?.showFirstRunHintIfNeeded() }
    )
    private lazy var dictation: DictationCoordinator = DictationCoordinator(
        state: state,
        history: history,
        recorder: recorder,
        ducker: ducker,
        engine: engine,
        overlay: overlay,
        hotkey: hotkey,
        models: models,
        onMenuRefresh: { [weak self] in self?.refreshMenu() },
        onOpenSettings: { [weak self] section in
            guard let self else { return }
            self.state.settingsSection = section
            self.showSettings()
        },
        isQuickHistoryVisible: { [weak self] in self?.quickHistory.isVisible ?? false },
        hideQuickHistory: { [weak self] in self?.quickHistory.hide(restoreFocus: false) }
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
    private var recoverItem: NSMenuItem?
    private var recoverSeparatorItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var permissionTimer: Timer?
    private var previewTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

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
        setupScratchpad()
        setupHotkey()
        dictation.setupRecorder()
        dictation.setupMemoryPressureHandler()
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
        case "command", "edit":
            toggleCommandMode()
        case "paste-last", "paste":
            pasteLastTranscript()
        case "history", "quick-history":
            toggleQuickHistory()
        case "scratchpad", "note":
            toggleScratchpad()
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

        let recoverMenuItem = NSMenuItem(
            title: L10n.tr("menu.recover_last"),
            action: #selector(recoverLastRecording),
            keyEquivalent: ""
        )
        recoverMenuItem.image = menuSymbol("arrow.counterclockwise.circle.fill")
        recoverMenuItem.target = self
        recoverMenuItem.isHidden = !dictation.hasPendingRecovery
        menu.addItem(recoverMenuItem)
        recoverItem = recoverMenuItem

        let recoverSep = NSMenuItem.separator()
        recoverSep.isHidden = !dictation.hasPendingRecovery
        menu.addItem(recoverSep)
        recoverSeparatorItem = recoverSep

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

        let commandItem = NSMenuItem(
            title: L10n.tr("menu.command_mode"),
            action: #selector(toggleCommandMode),
            keyEquivalent: "e"
        )
        commandItem.keyEquivalentModifierMask = [.control, .option]
        commandItem.image = menuSymbol("wand.and.stars")
        commandItem.target = self
        menu.addItem(commandItem)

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

        let scratchpadItem = NSMenuItem(title: L10n.tr("menu.scratchpad"), action: #selector(toggleScratchpad), keyEquivalent: "n")
        scratchpadItem.keyEquivalentModifierMask = [.control, .option]
        scratchpadItem.image = menuSymbol("note.text")
        scratchpadItem.target = self
        menu.addItem(scratchpadItem)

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
            self?.dictation.beginDictation(translate: false)
        }
        hotkey.onTranslatePress = { [weak self] in
            guard let self else { return }
            Log.write("hotkey press [translate]")
            if self.state.translatorEnabled {
                self.dictation.beginDictation(translate: true)
            } else {
                self.overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.6)
            }
        }
        hotkey.onUpgradeToTranslate = { [weak self] in
            self?.dictation.handleUpgradeToTranslate()
        }
        hotkey.onRelease = { [weak self] in
            Log.write("hotkey release")
            self?.dictation.endDictation()
        }
        hotkey.onHandsFreeLock = { [weak self] in
            self?.dictation.handleHandsFreeLock()
        }
        hotkey.onChordInterrupt = { [weak self] in
            guard let self, self.dictation.phase == .recording, self.dictation.cancelDictation() else { return }
            Log.write("hotkey chord interrupt (shortcut passed through)")
        }
        hotkey.onCancel = { [weak self] in
            guard let self, self.dictation.cancelDictation(allowDuringTranscription: true) else { return false }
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
        globalHotkey.setHandler(id: GlobalHotkey.commandModeID) { [weak self] in
            Log.write("global hotkey ⌃⌥E")
            self?.toggleCommandMode()
        }
        globalHotkey.setHandler(id: GlobalHotkey.scratchpadID) { [weak self] in
            Log.write("global hotkey ⌃⌥N")
            self?.toggleScratchpad()
        }
        globalHotkey.register()
    }

    private func setupScratchpad() {
        scratchpad.onCopy = { [weak self] text in
            TextInserter.copyToClipboard(text)
            self?.overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
        }
        scratchpad.onInsert = { [weak self] text in
            self?.dictation.insertTextOrCopy(text)
        }
    }

    private func setupQuickHistory() {
        quickHistory.onInsert = { [weak self] text in
            self?.dictation.insertTextOrCopy(text)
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

    // MARK: - Model & Menu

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
        let isIdle = (dictation.phase == .idle)
        modelStatusItem?.title = state.modelReady
            ? L10n.tr("menu.model_ready_named", active.name)
            : state.statusText
        modelStatusItem?.image = menuSymbol(state.modelReady ? "checkmark.circle" : "cpu")
        let hasLastText = dictation.hasLastText
        copyLastItem?.isEnabled = hasLastText
        pasteLastItem?.isEnabled = hasLastText
        translateDictateItem?.title = L10n.tr("menu.dictate_translate", state.translatorSettings.pairLabel)
        translateDictateItem?.isHidden = !state.translatorEnabled
        translateLastItem?.title = L10n.tr("menu.translate_last", state.translatorSettings.pairLabel)
        translateLastItem?.isHidden = !state.translatorEnabled
        translateLastItem?.isEnabled = state.translatorEnabled && isIdle && hasLastText

        let hasAudio = dictation.hasLastAudio
        let modelBusy = models.isLoadingModel || state.modelDownloading
        let showRecover = dictation.hasPendingRecovery && isIdle
        recoverItem?.isHidden = !dictation.hasPendingRecovery
        recoverItem?.isEnabled = showRecover && state.modelReady && !modelBusy
        recoverSeparatorItem?.isHidden = !dictation.hasPendingRecovery
        retranscribeLastItem?.isEnabled = hasAudio && isIdle && !modelBusy
        transcribeFileItem?.isEnabled = state.modelReady && isIdle && !modelBusy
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
                    item.isEnabled = isIdle && !modelBusy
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
            item.isEnabled = !modelBusy
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let manage = NSMenuItem(title: L10n.tr("menu.manage_models"), action: #selector(openModels), keyEquivalent: "")
        manage.image = menuSymbol("square.stack.3d.up")
        manage.target = self
        submenu.addItem(manage)
    }

    // MARK: - Menu Actions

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
        guard dictation.phase == .idle else { return }
        quickHistory.toggle()
    }

    @objc private func toggleScratchpad() {
        scratchpad.toggle()
    }

    @objc private func recoverLastRecording() {
        dictation.recoverLastRecording()
    }

    @objc private func toggleDictation() {
        dictation.toggleDictation()
    }

    @objc private func toggleTranslateDictation() {
        dictation.toggleTranslateDictation()
    }

    @objc private func toggleCommandMode() {
        dictation.toggleCommandMode()
    }

    @objc private func pasteLastTranscript() {
        dictation.pasteLastTranscript()
    }

    @objc private func copyLastTranscript() {
        dictation.copyLastTranscript()
    }

    @objc private func translateLastTranscript() {
        dictation.translateLastTranscript()
    }

    @objc private func retranscribeLastWithModel(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String else { return }
        dictation.retranscribeLast(withModelID: modelID)
    }

    @objc private func transcribeAudioFile() {
        dictation.transcribeAudioFile()
    }

    // MARK: - UI Windows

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
        scratchpad.model.flush()
        dictation.recovery.flush()
        ducker.restoreSync()
    }

    @objc private func quit() {
        history.flush()
        scratchpad.model.flush()
        dictation.recovery.flush()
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
