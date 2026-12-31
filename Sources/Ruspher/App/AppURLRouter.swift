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

/// Pure parser for the `ruspher://` URL scheme.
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
}
