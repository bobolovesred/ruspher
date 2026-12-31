import Foundation

enum AppCommand: String, Equatable {
    case dictate
    case translate
    case command
    case pasteLast = "paste-last"
    case quickHistory = "quick-history"
    case scratchpad
    case settings
    case stats
    case models
    case transcribeFile = "transcribe-file"
}

/// Target for parsed URL-scheme commands. Lets routing be tested with a spy
/// without constructing the full AppKit dependency graph.
protocol AppCommandTarget: AnyObject {
    func toggleDictation()
    func toggleTranslateDictation()
    func toggleCommandMode()
    func pasteLastTranscript()
    func toggleQuickHistory()
    func toggleScratchpad()
    func openSettings()
    func openStats()
    func openModels()
    func transcribeAudioFile()
}

/// Pure parser and dispatcher for the `ruspher://` URL scheme.
enum AppURLRouter {
    static func parse(_ url: URL) -> (action: String, command: AppCommand?)? {
        guard url.scheme?.lowercased() == "ruspher" else { return nil }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        return (action, command(for: action))
    }

    static func command(for action: String) -> AppCommand? {
        switch action {
        case "dictate", "toggle": return .dictate
        case "translate": return .translate
        case "command", "edit": return .command
        case "paste-last", "paste": return .pasteLast
        case "history", "quick-history": return .quickHistory
        case "scratchpad", "note": return .scratchpad
        case "settings": return .settings
        case "stats": return .stats
        case "models": return .models
        case "transcribe-file", "file": return .transcribeFile
        default: return nil
        }
    }

    static func dispatch(_ command: AppCommand, to target: AppCommandTarget) {
        switch command {
        case .dictate:
            target.toggleDictation()
        case .translate:
            target.toggleTranslateDictation()
        case .command:
            target.toggleCommandMode()
        case .pasteLast:
            target.pasteLastTranscript()
        case .quickHistory:
            target.toggleQuickHistory()
        case .scratchpad:
            target.toggleScratchpad()
        case .settings:
            target.openSettings()
        case .stats:
            target.openStats()
        case .models:
            target.openModels()
        case .transcribeFile:
            target.transcribeAudioFile()
        }
    }
}
