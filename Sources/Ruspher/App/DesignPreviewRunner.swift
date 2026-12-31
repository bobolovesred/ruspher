import AppKit

/// Handles the `--preview <mode>` design tool modes.
final class DesignPreviewRunner {
    private let overlay: OverlayController
    private let windows: WindowRouter
    private let state: AppState
    private var previewTimer: Timer?

    init(overlay: OverlayController, windows: WindowRouter, state: AppState) {
        self.overlay = overlay
        self.windows = windows
        self.state = state
    }

    deinit {
        previewTimer?.invalidate()
    }

    func handlePreviewIfNeeded(arguments: [String]) {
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
            windows.showSettings()
        case "models":
            state.settingsSection = .models
            windows.showSettings()
        case "onboarding":
            windows.showOnboarding()
        default:
            break
        }
    }
}
