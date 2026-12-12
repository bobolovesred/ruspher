import Foundation
import Combine

struct Replacement: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var from: String
    var to: String
}

/// Shared, observable application state (settings + model status).
final class AppState: ObservableObject {
    private enum Keys {
        static let replacements = "replacements"
        static let playSound = "playSound"
    }

    @Published var replacements: [Replacement] = [] {
        didSet { persistReplacements() }
    }
    @Published var playSound: Bool = true {
        didSet { UserDefaults.standard.set(playSound, forKey: Keys.playSound) }
    }

    // Model / runtime status
    @Published var modelReady: Bool = false
    @Published var modelDownloading: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var statusText: String = "Модель не загружена"
    @Published var lastError: String?
    @Published var axTrusted: Bool = false
    @Published var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @Published var settingsSection: SettingsSection = .general
    @Published var settingsQuery: String = ""

    init() {
        playSound = (UserDefaults.standard.object(forKey: Keys.playSound) as? Bool) ?? true
        if let data = UserDefaults.standard.data(forKey: Keys.replacements),
           let decoded = try? JSONDecoder().decode([Replacement].self, from: data) {
            replacements = decoded
        } else {
            replacements = [
                Replacement(from: "гитхаб", to: "GitHub"),
                Replacement(from: "кубернетес", to: "Kubernetes")
            ]
        }
    }

    func applyReplacements(to text: String) -> String {
        var result = text
        for rule in replacements where !rule.from.isEmpty {
            result = result.replacingOccurrences(of: rule.from, with: rule.to)
        }
        return result
    }

    private func persistReplacements() {
        if let data = try? JSONEncoder().encode(replacements) {
            UserDefaults.standard.set(data, forKey: Keys.replacements)
        }
    }
}
