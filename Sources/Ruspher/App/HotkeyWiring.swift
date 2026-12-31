import AppKit
import Combine

/// Wires `HotkeyMonitor` and `GlobalHotkey` callbacks to dictation and commands.
final class HotkeyWiring {
    private let state: AppState
    private let hotkey: HotkeyMonitor
    private let globalHotkey: GlobalHotkey
    private let dictation: DictationCoordinator
    private let overlay: OverlayController
    private let commands: AppCommandRouter
    private let isPreviewing: Bool

    private var cancellables: Set<AnyCancellable> = []

    init(
        state: AppState,
        hotkey: HotkeyMonitor,
        globalHotkey: GlobalHotkey,
        dictation: DictationCoordinator,
        overlay: OverlayController,
        commands: AppCommandRouter,
        isPreviewing: Bool
    ) {
        self.state = state
        self.hotkey = hotkey
        self.globalHotkey = globalHotkey
        self.dictation = dictation
        self.overlay = overlay
        self.commands = commands
        self.isPreviewing = isPreviewing
    }

    func start() {
        // Design previews must not steal the global hotkey from the real app.
        if isPreviewing { return }

        hotkey.triggerKey = state.settings.triggerKey
        state.$settings
            .map(\.triggerKey)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] key in
                self?.hotkey.triggerKey = key
                Log.write("trigger key changed to \(key.rawValue)")
            }
            .store(in: &cancellables)

        hotkey.onPress = { [weak self] in
            Log.write("hotkey press")
            self?.dictation.beginDictation(translate: false)
        }
        hotkey.onTranslatePress = { [weak self] in
            guard let self else { return }
            Log.write("hotkey press [translate]")
            if self.state.settings.translatorEnabled {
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
        hotkey.didStartRecording = { [weak self] in
            self?.dictation.phase == .recording
        }
        hotkey.start()

        globalHotkey.onTrigger = { [weak self] in
            Log.write("global hotkey ⌃⌥Space")
            self?.commands.toggleDictation()
        }
        globalHotkey.setHandler(id: GlobalHotkey.pasteLastID) { [weak self] in
            Log.write("global hotkey ⌃⌥V")
            self?.commands.pasteLastTranscript()
        }
        globalHotkey.setHandler(id: GlobalHotkey.quickHistoryID) { [weak self] in
            Log.write("global hotkey ⌃⌥H")
            self?.commands.toggleQuickHistory()
        }
        globalHotkey.setHandler(id: GlobalHotkey.translateDictationID) { [weak self] in
            Log.write("global hotkey ⌃⌥T")
            self?.commands.toggleTranslateDictation()
        }
        globalHotkey.setHandler(id: GlobalHotkey.commandModeID) { [weak self] in
            Log.write("global hotkey ⌥/")
            self?.commands.toggleCommandMode()
        }
        globalHotkey.setHandler(id: GlobalHotkey.scratchpadID) { [weak self] in
            Log.write("global hotkey ⌃⌥N")
            self?.commands.toggleScratchpad()
        }
        globalHotkey.register()
    }
}
