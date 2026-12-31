import Foundation

/// Loads and saves `AppSettings` in a single `UserDefaults` slot, migrating the
/// legacy per-key format on first launch.
final class SettingsStore {
    static let storageKey = "appSettings.v2"

    /// Legacy `UserDefaults` keys used before the v2 slot existed.
    static let legacyKeys = [
        "appLanguage",
        "replacements",
        "playSound",
        "autoSpace",
        "smartCase",
        "voiceCommands",
        "duckAudio",
        "triggerKey",
        "inputDeviceUID",
        "translatorEnabled",
        "translatorBackend",
        "translatorSourceLang",
        "translatorTargetLang",
        "translatorEndpoint",
        "translatorModel",
        "polishLevel",
        "polishStyle",
        "appProfiles"
    ]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AppSettings {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            return decoded
        }
        let migrated = Self.migrateLegacy(from: defaults)
        save(migrated)
        Self.removeLegacyKeys(from: defaults)
        Log.write("migrated settings to \(Self.storageKey)")
        return migrated
    }

    func save(_ settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    static func migrateLegacy(from defaults: UserDefaults) -> AppSettings {
        var settings = AppSettings()

        if let raw = defaults.string(forKey: "appLanguage"), let parsed = AppLanguage(rawValue: raw) {
            settings.appLanguage = parsed
        }
        if let data = defaults.data(forKey: "replacements"),
           let decoded = try? JSONDecoder().decode([Replacement].self, from: data) {
            settings.replacements = decoded
        }
        if let value = defaults.object(forKey: "playSound") as? Bool { settings.playSound = value }
        if let value = defaults.object(forKey: "autoSpace") as? Bool { settings.autoSpace = value }
        if let value = defaults.object(forKey: "smartCase") as? Bool { settings.smartCase = value }
        if let value = defaults.object(forKey: "voiceCommands") as? Bool { settings.voiceCommands = value }
        if let value = defaults.object(forKey: "duckAudio") as? Bool { settings.duckAudio = value }
        if let raw = defaults.string(forKey: "triggerKey"), let parsed = TriggerKey(rawValue: raw) {
            settings.triggerKey = parsed
        }
        settings.inputDeviceUID = defaults.string(forKey: "inputDeviceUID") ?? settings.inputDeviceUID
        if let value = defaults.object(forKey: "translatorEnabled") as? Bool { settings.translatorEnabled = value }
        if let raw = defaults.string(forKey: "translatorBackend"), let parsed = TranslationBackend(rawValue: raw) {
            settings.translatorBackend = parsed
        }
        if let raw = defaults.string(forKey: "translatorSourceLang"), let parsed = TranslationLanguage(rawValue: raw) {
            settings.translatorSourceLang = parsed
        }
        if let raw = defaults.string(forKey: "translatorTargetLang"), let parsed = TranslationLanguage(rawValue: raw) {
            settings.translatorTargetLang = parsed
        }
        settings.translatorEndpoint = defaults.string(forKey: "translatorEndpoint") ?? settings.translatorEndpoint
        settings.translatorModel = defaults.string(forKey: "translatorModel") ?? settings.translatorModel
        if let raw = defaults.string(forKey: "polishLevel"), let parsed = PolishLevel(rawValue: raw) {
            settings.polishLevel = parsed
        }
        if let raw = defaults.string(forKey: "polishStyle"), let parsed = PolishStyle(rawValue: raw) {
            settings.polishStyle = parsed
        }
        if let data = defaults.data(forKey: "appProfiles"),
           let decoded = try? JSONDecoder().decode([AppProfile].self, from: data) {
            settings.appProfiles = decoded
        }
        return settings
    }

    static func removeLegacyKeys(from defaults: UserDefaults) {
        for key in legacyKeys {
            if defaults.object(forKey: key) != nil {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

/// Owns the translator API key: migrates legacy plaintext `UserDefaults` and
/// Keychain entries into the injected secret store, with a UserDefaults fallback
/// if the secret store refuses the write.
final class SecretStoreMigrator {
    static let account = "translatorAPIKey"

    private let defaults: UserDefaults
    private let secretStore: SecretStoring

    init(defaults: UserDefaults, secretStore: SecretStoring) {
        self.defaults = defaults
        self.secretStore = secretStore
    }

    func load() -> String {
        if let legacyKey = defaults.string(forKey: Self.account), !legacyKey.isEmpty {
            if secretStore.set(legacyKey, account: Self.account) {
                defaults.removeObject(forKey: Self.account)
                Log.write("migrated translator API key to local secret store")
            }
            return legacyKey
        }

        if defaults.object(forKey: Self.account) != nil {
            defaults.removeObject(forKey: Self.account)
        }

        let storedKey = secretStore.get(account: Self.account)
        if storedKey == nil,
           secretStore is FileSecretStore,
           let keychainKey = KeychainStore.shared.get(account: Self.account),
           !keychainKey.isEmpty,
           secretStore.set(keychainKey, account: Self.account) {
            Log.write("migrated translator API key from Keychain to local secret store")
            return keychainKey
        }
        return storedKey ?? ""
    }

    func save(_ value: String) {
        if secretStore.set(value, account: Self.account) {
            defaults.removeObject(forKey: Self.account)
        } else {
            defaults.set(value, forKey: Self.account)
        }
    }
}
