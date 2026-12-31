import Foundation

/// Loads and saves `AppSettings` in a single `UserDefaults` slot, migrating the
/// legacy per-key format on first launch.
final class SettingsStore {
    static let storageKey = "appSettings.v2"
    static let corruptBackupPrefix = "appSettings.v2.corrupt."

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
        if let raw = defaults.object(forKey: Self.storageKey) {
            if let data = raw as? Data {
                do {
                    return try JSONDecoder().decode(AppSettings.self, from: data)
                } catch {
                    backupCorruptSlot(data: data, error: error)
                }
            } else {
                backupCorruptSlotValue(raw)
            }

            // The slot existed but could not be decoded. Backed up above; now
            // recover from legacy keys when available, otherwise defaults.
            let migration = Self.migrateLegacyWithDiagnostics(from: defaults)
            if save(migration.settings) {
                Self.removeLegacyKeys(from: defaults, except: migration.corruptKeys)
            }
            Log.write("recovered settings after corrupt \(Self.storageKey) from \(migration.settings == AppSettings() ? "defaults" : "legacy keys")")
            return migration.settings
        }

        let migration = Self.migrateLegacyWithDiagnostics(from: defaults)
        if save(migration.settings) {
            Self.removeLegacyKeys(from: defaults, except: migration.corruptKeys)
            Log.write("migrated settings to \(Self.storageKey)")
        } else {
            Log.write("failed to save migrated settings to \(Self.storageKey); legacy keys preserved")
        }
        return migration.settings
    }

    @discardableResult
    func save(_ settings: AppSettings) -> Bool {
        guard let data = try? JSONEncoder().encode(settings) else {
            Log.write("failed to encode settings")
            return false
        }
        defaults.set(data, forKey: Self.storageKey)
        return defaults.data(forKey: Self.storageKey) == data
    }

    private func backupCorruptSlot(data: Data, error: Error) {
        let backupKey = Self.corruptBackupKey()
        defaults.set(data, forKey: backupKey)
        Log.write("failed to decode \(Self.storageKey) (\(error)); backed up raw data to \(backupKey)")
    }

    private func backupCorruptSlotValue(_ raw: Any) {
        let backupKey = Self.corruptBackupKey()
        defaults.set(raw, forKey: backupKey)
        Log.write("unexpected non-data value in \(Self.storageKey); backed up to \(backupKey)")
    }

    private static func corruptBackupKey(now: Date = Date()) -> String {
        let timestamp = Int(now.timeIntervalSince1970 * 1000)
        return "\(corruptBackupPrefix)\(timestamp)"
    }

    static func legacyCorruptBackupKey(_ key: String) -> String {
        "legacy.\(key).corrupt"
    }

    static func hasLegacyKeys(in defaults: UserDefaults) -> Bool {
        legacyKeys.contains { defaults.object(forKey: $0) != nil }
    }

    static func migrateLegacy(from defaults: UserDefaults) -> AppSettings {
        migrateLegacyWithDiagnostics(from: defaults).settings
    }

    struct LegacyMigration {
        let settings: AppSettings
        let corruptKeys: Set<String>
    }

    static func migrateLegacyWithDiagnostics(from defaults: UserDefaults) -> LegacyMigration {
        var settings = AppSettings()
        var corruptKeys: Set<String> = []

        func backupCorruptData(_ data: Data, forKey key: String, error: Error) {
            defaults.set(data, forKey: legacyCorruptBackupKey(key))
            corruptKeys.insert(key)
            Log.write("failed to decode legacy \(key) (\(error)); backed up raw data to \(legacyCorruptBackupKey(key))")
        }

        if let raw = defaults.string(forKey: "appLanguage"), let parsed = AppLanguage(rawValue: raw) {
            settings.appLanguage = parsed
        }
        if let data = defaults.data(forKey: "replacements") {
            do {
                settings.replacements = try JSONDecoder().decode([Replacement].self, from: data)
            } catch {
                backupCorruptData(data, forKey: "replacements", error: error)
            }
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
        if let data = defaults.data(forKey: "appProfiles") {
            do {
                settings.appProfiles = try JSONDecoder().decode([AppProfile].self, from: data)
            } catch {
                backupCorruptData(data, forKey: "appProfiles", error: error)
            }
        }
        return LegacyMigration(settings: settings, corruptKeys: corruptKeys)
    }

    static func removeLegacyKeys(from defaults: UserDefaults) {
        removeLegacyKeys(from: defaults, except: [])
    }

    static func removeLegacyKeys(from defaults: UserDefaults, except preservedKeys: Set<String>) {
        for key in legacyKeys where !preservedKeys.contains(key) {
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
    static let keychainMigratedKey = "translatorAPIKey.keychainMigrated"
    static let clearPendingKey = "translatorAPIKey.clearPending"

    private let defaults: UserDefaults
    private let secretStore: SecretStoring
    private let legacyKeychain: SecretStoring
    private let allowsKeychainMigration: Bool

    init(
        defaults: UserDefaults,
        secretStore: SecretStoring,
        legacyKeychain: SecretStoring = KeychainStore.shared,
        migrateFromKeychain: Bool? = nil
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        self.legacyKeychain = legacyKeychain
        if let migrateFromKeychain {
            self.allowsKeychainMigration = migrateFromKeychain
        } else {
            // Preserve production behavior (only the file-backed store migrates
            // from Keychain), while allowing injected test keychains to opt in.
            self.allowsKeychainMigration = secretStore is FileSecretStore || !(legacyKeychain is KeychainStore)
        }
    }

    func load() -> String {
        // An explicit clear failed to delete the stored secret last time; keep
        // returning empty instead of resurrecting the old value.
        if defaults.bool(forKey: Self.clearPendingKey) {
            let cleared = clearStoredSecret()
            if cleared {
                defaults.removeObject(forKey: Self.clearPendingKey)
            }
            return ""
        }

        if let raw = defaults.object(forKey: Self.account) {
            if let legacyKey = raw as? String, !legacyKey.isEmpty {
                if secretStore.set(legacyKey, account: Self.account) {
                    defaults.removeObject(forKey: Self.account)
                    Log.write("migrated translator API key to local secret store")
                }
                return legacyKey
            }
            if raw is String {
                // Empty fallback written by an older build's failed clear: treat
                // it as an explicit clear so the old secret is not resurrected.
                _ = clearStoredSecret()
                defaults.removeObject(forKey: Self.account)
                defaults.set(true, forKey: Self.keychainMigratedKey)
                return ""
            }
            defaults.removeObject(forKey: Self.account)
        }

        if let storedKey = secretStore.get(account: Self.account) {
            return storedKey
        }

        if allowsKeychainMigration,
           !defaults.bool(forKey: Self.keychainMigratedKey),
           let keychainKey = legacyKeychain.get(account: Self.account),
           !keychainKey.isEmpty {
            if secretStore.set(keychainKey, account: Self.account) {
                defaults.set(true, forKey: Self.keychainMigratedKey)
                if !legacyKeychain.delete(account: Self.account) {
                    Log.write("keychain delete after migration failed; migration flag prevents re-import")
                }
                Log.write("migrated translator API key from Keychain to local secret store")
            } else {
                Log.write("failed to migrate translator API key from Keychain to local secret store")
            }
            return keychainKey
        }
        return ""
    }

    func save(_ value: String) {
        if value.isEmpty {
            defaults.removeObject(forKey: Self.account)
            let cleared = clearStoredSecret()
            defaults.set(true, forKey: Self.keychainMigratedKey)
            if cleared {
                defaults.removeObject(forKey: Self.clearPendingKey)
            } else {
                defaults.set(true, forKey: Self.clearPendingKey)
                Log.write("failed to clear translator API key; will retry on next launch")
            }
            return
        }

        if secretStore.set(value, account: Self.account) {
            defaults.removeObject(forKey: Self.account)
            defaults.removeObject(forKey: Self.clearPendingKey)
        } else {
            defaults.set(value, forKey: Self.account)
        }
    }

    @discardableResult
    private func clearStoredSecret() -> Bool {
        var cleared = secretStore.set("", account: Self.account)
        if !cleared {
            cleared = secretStore.delete(account: Self.account)
        }
        if secretStore.get(account: Self.account) != nil {
            cleared = false
        }
        if allowsKeychainMigration, !legacyKeychain.delete(account: Self.account) {
            Log.write("legacy keychain delete failed while clearing translator API key")
        }
        return cleared
    }
}
