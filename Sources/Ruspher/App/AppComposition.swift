import AppKit
import Darwin
import Foundation

/// Composition root: owns long-lived services and wires them together.
/// `AppDelegate` only forwards NSApplication lifecycle events here.
final class AppComposition {
    let state: AppState
    let history: HistoryStore
    let recorder = AudioRecorder()
    let ducker = AudioDucker()
    let engine = TranscriptionEngine()
    let overlay = OverlayController()
    let hotkey = HotkeyMonitor()
    let globalHotkey = GlobalHotkey()
    let preferences: UserDefaultsOnboardingPreferences
    let isPreviewing: Bool

    private let arguments: [String]
    private var didShutdown = false

    private lazy var quickHistory = QuickHistoryController(history: history)
    private lazy var scratchpad = ScratchpadController()

    private lazy var models: ModelCoordinator = ModelCoordinator(
        state: state,
        engine: engine,
        overlay: overlay,
        canSwitchModel: { [weak self] in self?.dictation.phase == .idle },
        onMenuRefresh: { [weak self] in self?.menu.refreshMenu() },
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
        onMenuRefresh: { [weak self] in self?.menu.refreshMenu() },
        onOpenSettings: { [weak self] section in
            guard let self else { return }
            self.state.settingsSection = section
            self.windows.showSettings()
        },
        isQuickHistoryVisible: { [weak self] in self?.quickHistory.isVisible ?? false },
        hideQuickHistory: { [weak self] in self?.quickHistory.hide(restoreFocus: false) }
    )

    private lazy var windows: WindowRouter = WindowRouter(
        state: state,
        history: history,
        overlay: overlay,
        models: models,
        preferences: preferences,
        isPreviewing: isPreviewing
    )

    private lazy var commands: AppCommandRouter = AppCommandRouter(
        state: state,
        dictation: dictation,
        models: models,
        quickHistory: quickHistory,
        scratchpad: scratchpad,
        windows: windows,
        overlay: overlay,
        onQuit: { [weak self] in self?.quit() }
    )

    private lazy var menu: StatusMenuController = StatusMenuController(
        state: state,
        dictation: dictation,
        models: models,
        commands: commands
    )

    private lazy var permissions: PermissionsCoordinator = PermissionsCoordinator(
        state: state,
        overlay: overlay,
        windows: windows,
        preferences: preferences,
        hotkey: hotkey,
        isPreviewing: isPreviewing
    )

    private lazy var hotkeys: HotkeyWiring = HotkeyWiring(
        state: state,
        hotkey: hotkey,
        globalHotkey: globalHotkey,
        dictation: dictation,
        overlay: overlay,
        commands: commands,
        isPreviewing: isPreviewing
    )

    private lazy var previewRunner: DesignPreviewRunner = DesignPreviewRunner(
        overlay: overlay,
        windows: windows,
        state: state
    )

    init(
        arguments: [String] = CommandLine.arguments,
        defaults: UserDefaults = .standard,
        secretStore: SecretStoring = FileSecretStore.shared,
        historyDirectory: URL? = nil,
        loadInputDevices: Bool = true
    ) {
        self.arguments = arguments
        self.state = AppState(
            defaults: defaults,
            secretStore: secretStore,
            loadInputDevices: loadInputDevices
        )
        self.history = HistoryStore(directory: historyDirectory)
        self.preferences = UserDefaultsOnboardingPreferences(defaults: defaults)
        self.isPreviewing = DesignPreviewSelection.parse(arguments: arguments).isPreviewing
    }

    // MARK: - Lifecycle

    func start() {
        Log.write("launch axTrusted=\(TextInserter.isAccessibilityTrusted()) modelPresent=\(ModelManager.shared.isModelPresent)")
        state.axTrusted = TextInserter.isAccessibilityTrusted()

        overlay.setup()
        overlay.onStateChange = { [weak self] overlayState in
            self?.menu.updateStatusIcon(overlayState)
        }

        menu.install()
        setupQuickHistory()
        setupScratchpad()
        hotkeys.start()
        dictation.setupRecorder()
        dictation.setupMemoryPressureHandler()
        permissions.requestOnLaunch()
        permissions.startPolling()
        models.prepareModel()
        presentStartupWindow()
        previewRunner.handlePreviewIfNeeded(arguments: arguments)
        scheduleUpdateCheck()
    }

    func open(urls: [URL]) {
        for url in urls {
            commands.handle(url: url)
        }
    }

    func handleReopen(hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { windows.showSettings() }
        return true
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        permissions.stop()
        history.flush()
        scratchpad.model.flush()
        dictation.recovery.flush()
        ducker.restoreSync()
    }

    func quit() {
        shutdown()
        // ggml's Metal teardown asserts in static destructors; exit directly.
        Log.flush()
        fflush(stdout)
        _exit(0)
    }

    // MARK: - Wiring

    private func setupQuickHistory() {
        quickHistory.onInsert = { [weak self] text in
            self?.commands.insertTextOrCopy(text)
        }
        quickHistory.onCopy = { [weak self] text in
            self?.commands.copyAndNotify(text)
        }
    }

    private func setupScratchpad() {
        scratchpad.onCopy = { [weak self] text in
            self?.commands.copyAndNotify(text)
        }
        scratchpad.onInsert = { [weak self] text in
            self?.commands.insertTextOrCopy(text)
        }
    }

    // MARK: - Startup

    private func presentStartupWindow() {
        guard !isPreviewing else { return }

        if !preferences.didCompleteOnboarding {
            if ModelManager.shared.isModelPresent && state.axTrusted {
                preferences.didCompleteOnboarding = true
            } else {
                windows.showOnboarding()
            }
        } else if !ModelManager.shared.isModelPresent {
            windows.showSettings()
        }
    }

    private func showFirstRunHintIfNeeded() {
        guard !preferences.didShowFirstRunHint else { return }
        preferences.didShowFirstRunHint = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.overlay.message(self.state.settings.triggerKey.shortLabel, autoHide: 3.5)
        }
    }

    private func scheduleUpdateCheck() {
        guard !isPreviewing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            UpdateChecker.checkIfNeeded { outcome in
                guard let self, case .available(let info) = outcome else { return }
                self.state.availableUpdate = info
            }
        }
    }
}
