import AppKit
import AVFoundation

/// Requests and polls microphone + Accessibility permissions on launch.
final class PermissionsCoordinator {
    private let state: AppState
    private let overlay: OverlayController
    private let windows: WindowRouter
    private let preferences: OnboardingPreferences
    private let hotkey: HotkeyMonitor
    private let isPreviewing: Bool

    private var permissionTimer: Timer?

    init(
        state: AppState,
        overlay: OverlayController,
        windows: WindowRouter,
        preferences: OnboardingPreferences,
        hotkey: HotkeyMonitor,
        isPreviewing: Bool
    ) {
        self.state = state
        self.overlay = overlay
        self.windows = windows
        self.preferences = preferences
        self.hotkey = hotkey
        self.isPreviewing = isPreviewing
    }

    func requestOnLaunch() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            guard !granted else { return }
            DispatchQueue.main.async {
                self?.overlay.message(L10n.tr("overlay.no_mic"), autoHide: 3)
            }
        }

        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if !trusted, preferences.didCompleteOnboarding, !isPreviewing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self else { return }
                self.windows.showSettings()
                self.windows.promptAccessibility()
            }
        }
    }

    func startPolling() {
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

    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    deinit {
        stop()
    }
}
