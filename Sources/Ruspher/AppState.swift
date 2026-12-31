import AppKit
import Foundation
import Combine

/// Shared, observable application state: persisted settings (via `SettingsStore`),
/// model/runtime status and transient UI state.
final class AppState: ObservableObject {
    private let settingsStore: SettingsStore
    private let secretMigrator: SecretStoreMigrator
    private var isInitialized = false

    // MARK: - Persisted settings

    @Published var settings: AppSettings {
        didSet {
            guard isInitialized, settings != oldValue else { return }
            settingsStore.save(settings)
            if settings.appLanguage != oldValue.appLanguage {
                L10n.configure(language: settings.appLanguage)
                refreshStatusText()
            }
            if settings.replacements != oldValue.replacements || settings.voiceCommands != oldValue.voiceCommands {
                processor = TextProcessor(rules: settings.replacements, voiceCommands: settings.voiceCommands)
            }
        }
    }

    /// Derived processor for the hot dictation path; recompiled when settings change.
    private var processor: TextProcessor

    /// Translator API key lives in the secret store, not in `AppSettings`.
    @Published var translatorAPIKey: String = "" {
        didSet {
            guard isInitialized, translatorAPIKey != oldValue else { return }
            secretMigrator.save(translatorAPIKey)
        }
    }

    var translatorSettings: TranslatorSettings {
        TranslatorSettings(
            backend: settings.translatorBackend,
            source: settings.translatorSourceLang,
            target: settings.translatorTargetLang,
            endpoint: settings.translatorEndpoint,
            model: settings.translatorModel,
            apiKey: translatorAPIKey
        )
    }

    // MARK: - Runtime / model status

    @Published var availableInputDevices: [AudioInputDevice] = []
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
    @Published var availableUpdate: AppUpdateInfo?
    @Published var checkingForUpdates: Bool = false
    @Published var updateStatusMessage: String?
    @Published var updateRepoPrivate: Bool = false

    // MARK: - Transient UI state

    @Published var settingsSection: SettingsSection = .general
    @Published var settingsQuery: String = ""
    @Published var copiedHistoryID: UUID?
    @Published var hoveredStatsDayID: Date?
    @Published var customModelName: String = ""
    @Published var customModelURL: String = ""

    init(
        defaults: UserDefaults = .standard,
        secretStore: SecretStoring = FileSecretStore.shared,
        loadInputDevices: Bool = true
    ) {
        self.settingsStore = SettingsStore(defaults: defaults)
        self.secretMigrator = SecretStoreMigrator(defaults: defaults, secretStore: secretStore)

        let loaded = settingsStore.load()
        self.settings = loaded
        self.processor = TextProcessor(rules: loaded.replacements, voiceCommands: loaded.voiceCommands)

        L10n.configure(language: loaded.appLanguage)
        statusText = L10n.tr("model.status.not_loaded")
        translatorAPIKey = secretMigrator.load()

        if loadInputDevices {
            availableInputDevices = AudioInputDevice.listInputDevices()
        }
        isInitialized = true
    }

    // MARK: - Status text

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

    // MARK: - Models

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

    // MARK: - Text processing (facade over TextProcessor)

    var protectedCapitalizedTerms: [String] {
        processor.protectedCapitalizedTerms
    }

    func applyReplacements(
        to text: String,
        now: Date = Date(),
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        processor.apply(to: text, now: now, clipboardProvider: clipboardProvider)
    }

    /// Merges imported dictionary rules, skipping blank keys and case-insensitive duplicates.
    @discardableResult
    func mergeReplacements(_ incoming: [Replacement]) -> Int {
        var merged = settings.replacements
        var existing = Set(merged.map { $0.from.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var added = 0
        for rule in incoming {
            let from = rule.from.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !from.isEmpty else { continue }
            let key = from.lowercased()
            guard !existing.contains(key) else { continue }
            existing.insert(key)
            merged.append(Replacement(from: from, to: rule.to))
            added += 1
        }
        if added > 0 {
            settings.replacements = merged
        }
        return added
    }

    static func applyReplacements(
        _ rules: [Replacement],
        to text: String,
        voiceCommands: Bool = true,
        now: Date = Date(),
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        ReplacementEngine.apply(
            rules: rules,
            to: text,
            voiceCommands: voiceCommands,
            now: now,
            clipboardProvider: clipboardProvider
        )
    }

    static func expandSnippetPlaceholders(
        _ text: String,
        now: Date = Date(),
        locale: Locale = L10n.locale,
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        ReplacementEngine.expandSnippetPlaceholders(
            text,
            now: now,
            locale: locale,
            clipboardProvider: clipboardProvider
        )
    }

    // MARK: - App profiles

    /// Adds starter per-app profiles without duplicating existing bundle IDs.
    @discardableResult
    func addStarterAppProfiles() -> Int {
        var existing = Set(settings.appProfiles.map(\.bundleID))
        var added = 0
        for profile in AppProfile.starterProfiles() where !existing.contains(profile.bundleID) {
            existing.insert(profile.bundleID)
            settings.appProfiles.append(profile)
            added += 1
        }
        return added
    }

    func effectiveFormatting(for bundleID: String?) -> AppProfileFormatting {
        settings.effectiveFormatting(for: bundleID)
    }
}
