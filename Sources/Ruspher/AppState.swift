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
        static let appLanguage = "appLanguage"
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

    private let defaults: UserDefaults
    private let secretStore: SecretStoring
    private var isInitialized = false

    @Published var appLanguage: AppLanguage = .system {
        didSet {
            guard isInitialized else { return }
            defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            L10n.overrideLanguage = appLanguage
            refreshStatusText()
        }
    }
    @Published var replacements: [Replacement] = [] {
        didSet {
            guard isInitialized else { return }
            persistReplacements()
        }
    }
    @Published var playSound: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(playSound, forKey: Keys.playSound)
        }
    }
    @Published var autoSpace: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(autoSpace, forKey: Keys.autoSpace)
        }
    }
    @Published var smartCase: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(smartCase, forKey: Keys.smartCase)
        }
    }
    @Published var voiceCommands: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(voiceCommands, forKey: Keys.voiceCommands)
        }
    }
    @Published var duckAudio: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(duckAudio, forKey: Keys.duckAudio)
        }
    }
    @Published var triggerKey: TriggerKey = .rightOption {
        didSet {
            guard isInitialized else { return }
            defaults.set(triggerKey.rawValue, forKey: Keys.triggerKey)
        }
    }
    /// Empty string means system default input device.
    @Published var inputDeviceUID: String = "" {
        didSet {
            guard isInitialized else { return }
            defaults.set(inputDeviceUID, forKey: Keys.inputDeviceUID)
        }
    }
    @Published var translatorEnabled: Bool = true {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorEnabled, forKey: Keys.translatorEnabled)
        }
    }
    @Published var translatorBackend: TranslationBackend = .apple {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorBackend.rawValue, forKey: Keys.translatorBackend)
        }
    }
    @Published var translatorSourceLang: TranslationLanguage = .ru {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorSourceLang.rawValue, forKey: Keys.translatorSourceLang)
        }
    }
    @Published var translatorTargetLang: TranslationLanguage = .en {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorTargetLang.rawValue, forKey: Keys.translatorTargetLang)
        }
    }
    @Published var translatorEndpoint: String = TranslatorSettings.defaultEndpoint {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorEndpoint, forKey: Keys.translatorEndpoint)
        }
    }
    @Published var translatorModel: String = TranslatorSettings.defaultModel {
        didSet {
            guard isInitialized else { return }
            defaults.set(translatorModel, forKey: Keys.translatorModel)
        }
    }
    @Published var translatorAPIKey: String = "" {
        didSet {
            guard isInitialized, translatorAPIKey != oldValue else { return }
            if secretStore.set(translatorAPIKey, account: Keys.translatorAPIKey) {
                defaults.removeObject(forKey: Keys.translatorAPIKey)
            } else {
                defaults.set(translatorAPIKey, forKey: Keys.translatorAPIKey)
            }
        }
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
    @Published var statusText: String = L10n.tr("model.status.not_loaded")
    var statusTextKey: String = "model.status.not_loaded"
    var statusTextArg: String? = nil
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
    @Published var updateRepoPrivate: Bool = false

    func setStatus(key: String, arg: String? = nil) {
        statusTextKey = key
        statusTextArg = arg
        refreshStatusText()
    }

    func refreshStatusText() {
        if let arg = statusTextArg {
            statusText = L10n.tr(statusTextKey, arg)
        } else {
            statusText = L10n.tr(statusTextKey)
        }
    }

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

    init(
        defaults: UserDefaults = .standard,
        secretStore: SecretStoring = KeychainStore.shared,
        loadInputDevices: Bool = true
    ) {
        self.defaults = defaults
        self.secretStore = secretStore

        if let rawLang = defaults.string(forKey: Keys.appLanguage),
           let parsedLang = AppLanguage(rawValue: rawLang) {
            appLanguage = parsedLang
        }
        L10n.overrideLanguage = appLanguage
        statusText = L10n.tr("model.status.not_loaded")

        playSound = (defaults.object(forKey: Keys.playSound) as? Bool) ?? true
        autoSpace = (defaults.object(forKey: Keys.autoSpace) as? Bool) ?? true
        smartCase = (defaults.object(forKey: Keys.smartCase) as? Bool) ?? true
        voiceCommands = (defaults.object(forKey: Keys.voiceCommands) as? Bool) ?? true
        duckAudio = (defaults.object(forKey: Keys.duckAudio) as? Bool) ?? true
        if let rawKey = defaults.string(forKey: Keys.triggerKey),
           let parsedKey = TriggerKey(rawValue: rawKey) {
            triggerKey = parsedKey
        }
        inputDeviceUID = defaults.string(forKey: Keys.inputDeviceUID) ?? ""
        translatorEnabled = (defaults.object(forKey: Keys.translatorEnabled) as? Bool) ?? true
        if let rawBackend = defaults.string(forKey: Keys.translatorBackend),
           let parsedBackend = TranslationBackend(rawValue: rawBackend) {
            translatorBackend = parsedBackend
        }
        if let rawSource = defaults.string(forKey: Keys.translatorSourceLang),
           let parsedSource = TranslationLanguage(rawValue: rawSource) {
            translatorSourceLang = parsedSource
        }
        if let rawTarget = defaults.string(forKey: Keys.translatorTargetLang),
           let parsedTarget = TranslationLanguage(rawValue: rawTarget) {
            translatorTargetLang = parsedTarget
        }
        translatorEndpoint = defaults.string(forKey: Keys.translatorEndpoint) ?? TranslatorSettings.defaultEndpoint
        translatorModel = defaults.string(forKey: Keys.translatorModel) ?? TranslatorSettings.defaultModel

        // Migrate any legacy plaintext API key from UserDefaults into Keychain.
        if let legacyKey = defaults.string(forKey: Keys.translatorAPIKey), !legacyKey.isEmpty {
            translatorAPIKey = legacyKey
            if secretStore.set(legacyKey, account: Keys.translatorAPIKey) {
                defaults.removeObject(forKey: Keys.translatorAPIKey)
                Log.write("migrated translator API key to Keychain")
            }
        } else {
            if defaults.object(forKey: Keys.translatorAPIKey) != nil {
                defaults.removeObject(forKey: Keys.translatorAPIKey)
            }
            translatorAPIKey = secretStore.get(account: Keys.translatorAPIKey) ?? ""
        }

        if loadInputDevices {
            availableInputDevices = AudioInputDevice.listInputDevices()
        }
        if let data = defaults.data(forKey: Keys.replacements),
           let decoded = try? JSONDecoder().decode([Replacement].self, from: data) {
            replacements = decoded
        } else {
            replacements = [
                Replacement(from: "гитхаб", to: "GitHub"),
                Replacement(from: "кубернетес", to: "Kubernetes")
            ]
        }

        isInitialized = true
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
            defaults.set(data, forKey: Keys.replacements)
        }
    }
}
