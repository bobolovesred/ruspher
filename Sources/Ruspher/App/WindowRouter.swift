import AppKit
import Combine
import SwiftUI

/// Owns the settings and onboarding windows, including their SwiftUI view models.
final class WindowRouter: NSObject, NSWindowDelegate {
    private let state: AppState
    private let history: HistoryStore
    private let overlay: OverlayController
    private let models: ModelCoordinator
    private let preferences: OnboardingPreferences

    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    var onOnboardingWindowClosed: (() -> Void)?

    let isPreviewing: Bool

    init(
        state: AppState,
        history: HistoryStore,
        overlay: OverlayController,
        models: ModelCoordinator,
        preferences: OnboardingPreferences,
        isPreviewing: Bool
    ) {
        self.state = state
        self.history = history
        self.overlay = overlay
        self.models = models
        self.preferences = preferences
        self.isPreviewing = isPreviewing
        super.init()

        state.$settings
            .map(\.appLanguage)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.onboardingWindow?.title = L10n.tr("onboarding.window_title")
            }
            .store(in: &cancellables)
    }

    // MARK: - Settings

    func showSettings() {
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

    // MARK: - Onboarding

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(
                state: state,
                onDownload: { [weak self] in
                    self?.models.downloadModel()
                },
                onCheckPermissions: { [weak self] in
                    self?.checkPermissions()
                },
                onFinish: { [weak self] in
                    self?.finishOnboarding()
                }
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

    func closeOnboarding() {
        guard let window = onboardingWindow else { return }
        // Detach first so the delegate callback from close() cannot fire the
        // completion twice; finish the bookkeeping explicitly below.
        onboardingWindow = nil
        window.close()
        onboardingDidClose()
    }

    func finishOnboarding() {
        preferences.didCompleteOnboarding = true
        closeOnboarding()

        if !ModelManager.shared.isModelPresent {
            showSettings()
        } else if !state.axTrusted {
            checkPermissions()
        } else {
            overlay.message(state.settings.triggerKey.shortLabel, autoHide: 3)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == onboardingWindow else { return }
        onboardingWindow = nil
        onboardingDidClose()
    }

    private func onboardingDidClose() {
        preferences.didCompleteOnboarding = true
        onOnboardingWindowClosed?()
    }

    // MARK: - Permissions helpers

    func checkPermissions() {
        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if trusted {
            overlay.message(L10n.tr("overlay.access_granted"), autoHide: 1.2)
            return
        }
        promptAccessibility()
    }

    func promptAccessibility() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("alert.ax.title")
        alert.informativeText = L10n.tr("alert.ax.body")
        alert.addButton(withTitle: L10n.tr("alert.ax.open_settings"))
        alert.addButton(withTitle: L10n.tr("alert.ax.later"))
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
