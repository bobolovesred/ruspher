import AppKit
import Foundation

/// Single target for menu items, URL-scheme commands, global hotkeys and panel
/// callbacks. Keeps AppKit selectors out of `AppDelegate` and `AppComposition`.
final class AppCommandRouter: NSObject, AppCommandTarget {
    private let state: AppState
    private let dictation: DictationCoordinator
    private let models: ModelCoordinator
    private let quickHistory: QuickHistoryController
    private let scratchpad: ScratchpadController
    private let windows: WindowRouter
    private let overlay: OverlayController
    private let onQuit: () -> Void

    init(
        state: AppState,
        dictation: DictationCoordinator,
        models: ModelCoordinator,
        quickHistory: QuickHistoryController,
        scratchpad: ScratchpadController,
        windows: WindowRouter,
        overlay: OverlayController,
        onQuit: @escaping () -> Void
    ) {
        self.state = state
        self.dictation = dictation
        self.models = models
        self.quickHistory = quickHistory
        self.scratchpad = scratchpad
        self.windows = windows
        self.overlay = overlay
        self.onQuit = onQuit
    }

    // MARK: - Dictation

    @objc func toggleDictation() {
        dictation.toggleDictation()
    }

    @objc func toggleTranslateDictation() {
        dictation.toggleTranslateDictation()
    }

    @objc func toggleCommandMode() {
        dictation.toggleCommandMode()
    }

    @objc func pasteLastTranscript() {
        dictation.pasteLastTranscript()
    }

    @objc func copyLastTranscript() {
        dictation.copyLastTranscript()
    }

    @objc func translateLastTranscript() {
        dictation.translateLastTranscript()
    }

    @objc func recoverLastRecording() {
        dictation.recoverLastRecording()
    }

    @objc func transcribeAudioFile() {
        dictation.transcribeAudioFile()
    }

    @objc func retranscribeLastWithModel(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String else { return }
        dictation.retranscribeLast(withModelID: modelID)
    }

    // MARK: - Models

    @objc func selectModelFromMenu(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String,
              let preset = state.models.first(where: { $0.id == modelID }) else { return }
        if ModelManager.shared.isPresent(preset) {
            models.selectAndLoadModel(preset, notify: true)
        } else {
            state.settingsSection = .models
            windows.showSettings()
            models.downloadModel(preset)
        }
    }

    // MARK: - Panels

    /// Panels steal focus from the target app, so they may only be opened while
    /// no dictation operation is in flight.
    static func canTogglePanel(phase: DictationCoordinator.Phase) -> Bool {
        phase == .idle
    }

    @objc func toggleQuickHistory() {
        guard Self.canTogglePanel(phase: dictation.phase) else { return }
        quickHistory.toggle()
    }

    @objc func toggleScratchpad() {
        guard Self.canTogglePanel(phase: dictation.phase) else { return }
        scratchpad.toggle()
    }

    func insertTextOrCopy(_ text: String) {
        dictation.insertTextOrCopy(text)
    }

    func copyAndNotify(_ text: String) {
        TextInserter.copyToClipboard(text)
        overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
    }

    // MARK: - Windows / navigation

    @objc func openSettings() {
        state.settingsSection = .general
        windows.showSettings()
    }

    @objc func openHistory() {
        state.settingsSection = .history
        windows.showSettings()
    }

    @objc func openStats() {
        state.settingsSection = .stats
        windows.showSettings()
    }

    @objc func openModels() {
        state.settingsSection = .models
        windows.showSettings()
    }

    // MARK: - Updates / quit

    @objc func openUpdatePage() {
        guard let url = state.availableUpdate?.releaseURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func quit() {
        onQuit()
    }

    // MARK: - URL scheme

    func handle(url: URL) {
        guard let parsed = AppURLRouter.parse(url) else { return }
        Log.write("url action=\(parsed.action)")
        guard let command = parsed.command else {
            Log.write("url action ignored: \(parsed.action)")
            return
        }
        AppURLRouter.dispatch(command, to: self)
    }
}
