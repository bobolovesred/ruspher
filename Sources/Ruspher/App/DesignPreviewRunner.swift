import AppKit

/// Valid `--preview <mode>` design tool modes.
enum DesignPreviewMode: String, CaseIterable {
    case recording
    case transcribing
    case message
    case settings
    case models
    case onboarding
}

/// Parsed result of a `--preview` argument. Invalid or missing modes are not
/// treated as previews, so the app falls back to its normal GUI instead of
/// launching with disabled hotkeys and no windows.
enum DesignPreviewSelection: Equatable {
    case none
    case mode(DesignPreviewMode)
    case invalid(String?)

    static func parse(arguments: [String]) -> DesignPreviewSelection {
        guard let index = arguments.firstIndex(of: "--preview") else { return .none }
        guard index + 1 < arguments.count else { return .invalid(nil) }
        let raw = arguments[index + 1]
        guard let mode = DesignPreviewMode(rawValue: raw) else { return .invalid(raw) }
        return .mode(mode)
    }

    var mode: DesignPreviewMode? {
        guard case .mode(let mode) = self else { return nil }
        return mode
    }

    var isPreviewing: Bool {
        mode != nil
    }
}

/// Handles the `--preview <mode>` design tool modes.
final class DesignPreviewRunner {
    private let overlay: OverlayController
    private let windows: WindowRouter
    private let state: AppState
    private var previewTimer: Timer?
    private var didHandleArguments = false

    init(overlay: OverlayController, windows: WindowRouter, state: AppState) {
        self.overlay = overlay
        self.windows = windows
        self.state = state
    }

    deinit {
        previewTimer?.invalidate()
    }

    func handlePreviewIfNeeded(arguments: [String]) {
        guard !didHandleArguments else { return }
        switch DesignPreviewSelection.parse(arguments: arguments) {
        case .none:
            return
        case .invalid(let raw):
            if let raw {
                Log.write("preview ignored: unknown mode \(raw)")
            } else {
                Log.write("preview ignored: missing mode")
            }
            return
        case .mode(let mode):
            didHandleArguments = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.runPreview(mode)
            }
        }
    }

    private func runPreview(_ mode: DesignPreviewMode) {
        previewTimer?.invalidate()
        previewTimer = nil
        switch mode {
        case .recording:
            overlay.show(.recording)
            previewTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                let t = Date().timeIntervalSinceReferenceDate
                let level = Float(0.18 + 0.75 * abs(sin(t * 3.1) * cos(t * 1.7)))
                self?.overlay.model.pushLevel(level)
            }
        case .transcribing:
            overlay.show(.transcribing)
        case .message:
            overlay.message("Пример сообщения", autoHide: 30)
        case .settings:
            windows.showSettings()
        case .models:
            state.settingsSection = .models
            windows.showSettings()
        case .onboarding:
            windows.showOnboarding()
        }
    }
}
