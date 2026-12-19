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
        static let autoSpace = "autoSpace"
        static let smartCase = "smartCase"
        static let voiceCommands = "voiceCommands"
        static let duckAudio = "duckAudio"
        static let triggerKey = "triggerKey"
        static let inputDeviceUID = "inputDeviceUID"
        static let translatorEnabled = "translatorEnabled"
        static let translatorBackend = "translatorBackend"
        static let translatorSourceLang = "translatorSourceLang"
        static let translatorTargetLang = "translatorTargetLang"
        static let translatorEndpoint = "translatorEndpoint"
        static let translatorModel = "translatorModel"
        static let translatorAPIKey = "translatorAPIKey"
    }

    @Published var replacements: [Replacement] = [] {
        didSet { persistReplacements() }
    }
    @Published var playSound: Bool = true {
        didSet { UserDefaults.standard.set(playSound, forKey: Keys.playSound) }
    }
    @Published var autoSpace: Bool = true {
        didSet { UserDefaults.standard.set(autoSpace, forKey: Keys.autoSpace) }
    }
    @Published var smartCase: Bool = true {
        didSet { UserDefaults.standard.set(smartCase, forKey: Keys.smartCase) }
    }
    @Published var voiceCommands: Bool = true {
        didSet { UserDefaults.standard.set(voiceCommands, forKey: Keys.voiceCommands) }
    }
    @Published var duckAudio: Bool = true {
        didSet { UserDefaults.standard.set(duckAudio, forKey: Keys.duckAudio) }
    }
    @Published var triggerKey: TriggerKey = .rightOption {
        didSet { UserDefaults.standard.set(triggerKey.rawValue, forKey: Keys.triggerKey) }
    }
    /// Empty string means system default input device.
    @Published var inputDeviceUID: String = "" {
        didSet { UserDefaults.standard.set(inputDeviceUID, forKey: Keys.inputDeviceUID) }
    }
    @Published var translatorEnabled: Bool = true {
        didSet { UserDefaults.standard.set(translatorEnabled, forKey: Keys.translatorEnabled) }
    }
    @Published var translatorBackend: TranslationBackend = .apple {
        didSet { UserDefaults.standard.set(translatorBackend.rawValue, forKey: Keys.translatorBackend) }
    }
    @Published var translatorSourceLang: TranslationLanguage = .ru {
        didSet { UserDefaults.standard.set(translatorSourceLang.rawValue, forKey: Keys.translatorSourceLang) }
    }
    @Published var translatorTargetLang: TranslationLanguage = .en {
        didSet { UserDefaults.standard.set(translatorTargetLang.rawValue, forKey: Keys.translatorTargetLang) }
    }
    @Published var translatorEndpoint: String = TranslatorSettings.defaultEndpoint {
        didSet { UserDefaults.standard.set(translatorEndpoint, forKey: Keys.translatorEndpoint) }
    }
    @Published var translatorModel: String = TranslatorSettings.defaultModel {
        didSet { UserDefaults.standard.set(translatorModel, forKey: Keys.translatorModel) }
    }
    @Published var translatorAPIKey: String = "" {
        didSet { UserDefaults.standard.set(translatorAPIKey, forKey: Keys.translatorAPIKey) }
    }
    @Published var availableInputDevices: [AudioInputDevice] = []

    var translatorSettings: TranslatorSettings {
        TranslatorSettings(
            backend: translatorBackend,
            source: translatorSourceLang,
            target: translatorTargetLang,
            endpoint: translatorEndpoint,
            model: translatorModel,
            apiKey: translatorAPIKey
        )
    }

    // Model / runtime status
    @Published var models: [ModelPreset] = ModelManager.shared.allModels
    @Published var activeModelID: String = ModelManager.shared.activeModelID
    @Published var modelReady: Bool = false
    @Published var modelLoading: Bool = false
    @Published var modelDownloading: Bool = false
    @Published var downloadingModelID: String?
    @Published var downloadProgress: Double = 0
    @Published var statusText: String = "Модель не загружена"
    @Published var loadedArch: String?
    @Published var lastError: String?
    @Published var axTrusted: Bool = false
    @Published var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @Published var settingsSection: SettingsSection = .general
    @Published var settingsQuery: String = ""
    @Published var copiedHistoryID: UUID?
    @Published var hoveredStatsDayID: Date?
    @Published var customModelName: String = ""
    @Published var customModelURL: String = ""
    @Published var availableUpdate: AppUpdateInfo?
    @Published var checkingForUpdates: Bool = false
    @Published var updateStatusMessage: String?

    var activeModel: ModelPreset {
        models.first(where: { $0.id == activeModelID }) ?? ModelPreset.builtIn[0]
    }

    func syncModelsFromManager() {
        models = ModelManager.shared.allModels
        activeModelID = ModelManager.shared.activeModelID
    }

    func refreshInputDevices() {
        availableInputDevices = AudioInputDevice.listInputDevices()
    }

    init() {
        playSound = (UserDefaults.standard.object(forKey: Keys.playSound) as? Bool) ?? true
        autoSpace = (UserDefaults.standard.object(forKey: Keys.autoSpace) as? Bool) ?? true
        smartCase = (UserDefaults.standard.object(forKey: Keys.smartCase) as? Bool) ?? true
        voiceCommands = (UserDefaults.standard.object(forKey: Keys.voiceCommands) as? Bool) ?? true
        duckAudio = (UserDefaults.standard.object(forKey: Keys.duckAudio) as? Bool) ?? true
        if let rawKey = UserDefaults.standard.string(forKey: Keys.triggerKey),
           let parsedKey = TriggerKey(rawValue: rawKey) {
            triggerKey = parsedKey
        }
        inputDeviceUID = UserDefaults.standard.string(forKey: Keys.inputDeviceUID) ?? ""
        translatorEnabled = (UserDefaults.standard.object(forKey: Keys.translatorEnabled) as? Bool) ?? true
        if let rawBackend = UserDefaults.standard.string(forKey: Keys.translatorBackend),
           let parsedBackend = TranslationBackend(rawValue: rawBackend) {
            translatorBackend = parsedBackend
        }
        if let rawSource = UserDefaults.standard.string(forKey: Keys.translatorSourceLang),
           let parsedSource = TranslationLanguage(rawValue: rawSource) {
            translatorSourceLang = parsedSource
        }
        if let rawTarget = UserDefaults.standard.string(forKey: Keys.translatorTargetLang),
           let parsedTarget = TranslationLanguage(rawValue: rawTarget) {
            translatorTargetLang = parsedTarget
        }
        translatorEndpoint = UserDefaults.standard.string(forKey: Keys.translatorEndpoint) ?? TranslatorSettings.defaultEndpoint
        translatorModel = UserDefaults.standard.string(forKey: Keys.translatorModel) ?? TranslatorSettings.defaultModel
        translatorAPIKey = UserDefaults.standard.string(forKey: Keys.translatorAPIKey) ?? ""
        availableInputDevices = AudioInputDevice.listInputDevices()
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

    var protectedCapitalizedTerms: [String] {
        replacements
            .map { $0.to.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && ($0.first?.isUppercase == true) }
    }

    func applyReplacements(to text: String) -> String {
        Self.applyReplacements(replacements, to: text, voiceCommands: voiceCommands)
    }

    static func applyReplacements(_ rules: [Replacement], to text: String, voiceCommands: Bool = true) -> String {
        var result = text
        for rule in rules where !rule.from.isEmpty {
            let expandedTo = rule.to
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\t", with: "\t")
            let escaped = NSRegularExpression.escapedPattern(for: rule.from)
            let prefix = rule.from.first.map(isWordChar) == true ? "(?<![\\p{L}\\p{N}_])" : ""
            let suffix = rule.from.last.map(isWordChar) == true ? "(?![\\p{L}\\p{N}_])" : ""
            let pattern = prefix + escaped + suffix
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                result = result.replacingOccurrences(of: rule.from, with: expandedTo, options: .caseInsensitive)
                continue
            }
            let template = NSRegularExpression.escapedTemplate(for: expandedTo)
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }

        if voiceCommands {
            result = applyVoiceCommands(to: result)
        }
        return result
    }

    private static func applyVoiceCommands(to text: String) -> String {
        let commands: [(pattern: String, replacement: String)] = [
            ("[ \\t]*[,;:]?[ \\t]*(?<![\\p{L}\\p{N}_])новый\\s+абзац(?![\\p{L}\\p{N}_])[.,!?;:]*[ \\t]*", "\n\n"),
            ("[ \\t]*[,;:]?[ \\t]*(?<![\\p{L}\\p{N}_])новая\\s+строка(?![\\p{L}\\p{N}_])[.,!?;:]*[ \\t]*", "\n")
        ]
        var result = text
        for command in commands {
            guard let regex = try? NSRegularExpression(pattern: command.pattern, options: [.caseInsensitive]) else {
                continue
            }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: command.replacement)
        }
        return result
    }

    private static func isWordChar(_ character: Character) -> Bool {
        character == "_" || character.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
    }

    private func persistReplacements() {
        if let data = try? JSONEncoder().encode(replacements) {
            UserDefaults.standard.set(data, forKey: Keys.replacements)
        }
    }
}
