import Foundation
import XCTest
@testable import Ruspher

private final class FailingDeleteSecretStore: SecretStoring {
    var storage: [String: String] = [:]
    var failWrites = false

    func get(account: String) -> String? {
        storage[account]
    }

    func set(_ value: String, account: String) -> Bool {
        if failWrites { return false }
        if value.isEmpty {
            storage.removeValue(forKey: account)
        } else {
            storage[account] = value
        }
        return true
    }

    func delete(account: String) -> Bool {
        if failWrites { return false }
        storage.removeValue(forKey: account)
        return true
    }
}

private final class FailingKeychainStore: SecretStoring {
    var storage: [String: String] = [:]

    func get(account: String) -> String? {
        storage[account]
    }

    func set(_ value: String, account: String) -> Bool {
        if value.isEmpty { return delete(account: account) }
        storage[account] = value
        return true
    }

    func delete(account: String) -> Bool {
        // Simulates a Keychain delete failure: the legacy item stays behind.
        false
    }
}

final class SettingsFixTests: XCTestCase {
    // MARK: - Tolerant settings decoding

    func testSettingsDecodeToleratesUnknownEnumsWrongTypesAndBrokenArrayElements() {
        let (defaults, _) = makeTestDefaults(self)
        let json = """
        {
          "appLanguage": "en",
          "playSound": false,
          "autoSpace": "not-a-bool",
          "triggerKey": "futureKey",
          "polishLevel": "clean",
          "translatorBackend": "future-backend",
          "translatorSourceLang": "xx",
          "inputDeviceUID": 123,
          "replacements": [
            {"from": "a", "to": "b"},
            "broken",
            {"from": "c", "to": "d"}
          ],
          "appProfiles": [
            {
              "id": "\(UUID().uuidString)",
              "bundleID": "com.example.app",
              "appName": "Example",
              "polishLevel": "off",
              "polishStyle": "auto",
              "autoSpace": true,
              "smartCase": true,
              "stripTrailingPeriod": false
            },
            "broken-profile"
          ]
        }
        """
        defaults.set(Data(json.utf8), forKey: SettingsStore.storageKey)

        let settings = SettingsStore(defaults: defaults).load()

        // Known fields survive unknown enum raw values everywhere else.
        XCTAssertEqual(settings.appLanguage, .en)
        XCTAssertFalse(settings.playSound)
        XCTAssertEqual(settings.polishLevel, .clean)

        // Only the invalid fields fall back to defaults.
        XCTAssertTrue(settings.autoSpace)
        XCTAssertEqual(settings.triggerKey, .rightOption)
        XCTAssertEqual(settings.translatorBackend, .apple)
        XCTAssertEqual(settings.translatorSourceLang, .ru)
        XCTAssertEqual(settings.inputDeviceUID, "")

        // Broken array elements are skipped, good ones preserved.
        XCTAssertEqual(settings.replacements.map(\.from), ["a", "c"])
        XCTAssertEqual(settings.replacements.map(\.to), ["b", "d"])
        XCTAssertEqual(settings.appProfiles.map(\.bundleID), ["com.example.app"])

        // A tolerant decode is not a corrupt payload.
        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.corruptBackupPrefix) }
        XCTAssertTrue(backupKeys.isEmpty)
    }

    func testSettingsDecodeFallsBackWhenArrayFieldHasWrongType() {
        let (defaults, _) = makeTestDefaults(self)
        let json = """
        {
          "playSound": false,
          "replacements": "not-an-array",
          "appProfiles": 42
        }
        """
        defaults.set(Data(json.utf8), forKey: SettingsStore.storageKey)

        let settings = SettingsStore(defaults: defaults).load()
        XCTAssertFalse(settings.playSound)
        XCTAssertEqual(settings.replacements, Replacement.defaults)
        XCTAssertEqual(settings.appProfiles, [])
    }

    func testCorruptV2SlotIsBackedUpWithoutLosingRawData() {
        let (defaults, _) = makeTestDefaults(self)
        let corrupt = Data("{\"playSound\": false".utf8)
        defaults.set(corrupt, forKey: SettingsStore.storageKey)

        let settings = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(settings, AppSettings())

        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.corruptBackupPrefix) }
        XCTAssertEqual(backupKeys.count, 1)
        XCTAssertEqual(defaults.data(forKey: backupKeys[0]), corrupt)
    }

    func testCorruptV2SlotRecoversFromLegacyKeysAfterBackup() {
        let (defaults, _) = makeTestDefaults(self)
        let corrupt = Data("not-json-at-all".utf8)
        defaults.set(corrupt, forKey: SettingsStore.storageKey)
        defaults.set("en", forKey: "appLanguage")
        defaults.set(false, forKey: "playSound")

        let settings = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(settings.appLanguage, .en)
        XCTAssertFalse(settings.playSound)

        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.corruptBackupPrefix) }
        XCTAssertEqual(backupKeys.count, 1)
        XCTAssertEqual(defaults.data(forKey: backupKeys[0]), corrupt)

        // Migrated settings were written back and clean legacy keys were removed.
        XCTAssertNil(defaults.object(forKey: "appLanguage"))
        XCTAssertNil(defaults.object(forKey: "playSound"))
        let reloaded = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(reloaded.appLanguage, .en)
        XCTAssertFalse(reloaded.playSound)
    }

    // MARK: - Legacy migration corruption

    func testCorruptLegacyJSONIsBackedUpAndPreserved() {
        let (defaults, _) = makeTestDefaults(self)
        let badReplacements = Data("[not-json".utf8)
        let badProfiles = Data("{broken".utf8)
        defaults.set(badReplacements, forKey: "replacements")
        defaults.set(badProfiles, forKey: "appProfiles")
        defaults.set(false, forKey: "playSound")

        let store = SettingsStore(defaults: defaults)
        let settings = store.load()

        XCTAssertEqual(settings.replacements, Replacement.defaults)
        XCTAssertEqual(settings.appProfiles, [])
        XCTAssertFalse(settings.playSound)

        XCTAssertEqual(defaults.data(forKey: SettingsStore.legacyCorruptBackupKey("replacements")), badReplacements)
        XCTAssertEqual(defaults.data(forKey: SettingsStore.legacyCorruptBackupKey("appProfiles")), badProfiles)
        // Corrupt legacy payloads stay in place; clean legacy keys are removed.
        XCTAssertEqual(defaults.data(forKey: "replacements"), badReplacements)
        XCTAssertEqual(defaults.data(forKey: "appProfiles"), badProfiles)
        XCTAssertNil(defaults.object(forKey: "playSound"))
        XCTAssertNotNil(defaults.data(forKey: SettingsStore.storageKey))
    }

    func testSettingsStoreSaveReportsSuccess() {
        let (defaults, _) = makeTestDefaults(self)
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.save(AppSettings()))
        XCTAssertNotNil(defaults.data(forKey: SettingsStore.storageKey))
    }

    // MARK: - Secret store migration and clearing

    func testKeychainMigrationDeletesLegacyRecordAndDoesNotResurrectAfterClear() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = TestSecretStore()
        let keychain = TestSecretStore()
        keychain.storage[SecretStoreMigrator.account] = "keychain-secret"

        let migrator = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: keychain
        )

        XCTAssertEqual(migrator.load(), "keychain-secret")
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "keychain-secret")
        XCTAssertNil(keychain.storage[SecretStoreMigrator.account])
        XCTAssertTrue(defaults.bool(forKey: SecretStoreMigrator.keychainMigratedKey))

        migrator.save("")
        XCTAssertNil(secrets.storage[SecretStoreMigrator.account])

        let reloaded = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: keychain
        )
        XCTAssertEqual(reloaded.load(), "")
    }

    func testKeychainMigrationFlagPreventsReimportWhenKeychainDeleteFails() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = TestSecretStore()
        let keychain = FailingKeychainStore()
        keychain.storage[SecretStoreMigrator.account] = "keychain-secret"

        let migrator = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: keychain,
            migrateFromKeychain: true
        )

        XCTAssertEqual(migrator.load(), "keychain-secret")
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "keychain-secret")
        // Delete failed, but the migration flag still prevents a second import.
        XCTAssertEqual(keychain.storage[SecretStoreMigrator.account], "keychain-secret")
        XCTAssertTrue(defaults.bool(forKey: SecretStoreMigrator.keychainMigratedKey))

        migrator.save("")
        XCTAssertNil(secrets.storage[SecretStoreMigrator.account])

        let reloaded = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: keychain,
            migrateFromKeychain: true
        )
        XCTAssertEqual(reloaded.load(), "")
    }

    func testFailedKeychainMigrationKeepsValueForCurrentSessionAndRetriesLater() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = TestSecretStore()
        secrets.shouldFailSet = true
        let keychain = TestSecretStore()
        keychain.storage[SecretStoreMigrator.account] = "keychain-secret"

        let migrator = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: keychain
        )

        XCTAssertEqual(migrator.load(), "keychain-secret")
        XCTAssertFalse(defaults.bool(forKey: SecretStoreMigrator.keychainMigratedKey))
        XCTAssertEqual(keychain.storage[SecretStoreMigrator.account], "keychain-secret")

        secrets.shouldFailSet = false
        XCTAssertEqual(migrator.load(), "keychain-secret")
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "keychain-secret")
        XCTAssertNil(keychain.storage[SecretStoreMigrator.account])
        XCTAssertTrue(defaults.bool(forKey: SecretStoreMigrator.keychainMigratedKey))
    }

    func testFailedClearDoesNotResurrectSecretAndRetriesDeletion() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = FailingDeleteSecretStore()
        let legacyKeychain = TestSecretStore()
        secrets.storage[SecretStoreMigrator.account] = "old-secret"

        let migrator = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: legacyKeychain
        )
        XCTAssertEqual(migrator.load(), "old-secret")

        secrets.failWrites = true
        migrator.save("")
        XCTAssertNil(defaults.string(forKey: SecretStoreMigrator.account))
        XCTAssertTrue(defaults.bool(forKey: SecretStoreMigrator.clearPendingKey))
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "old-secret")

        let pending = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: legacyKeychain
        )
        XCTAssertEqual(pending.load(), "")
        XCTAssertTrue(defaults.bool(forKey: SecretStoreMigrator.clearPendingKey))

        // Once deletion succeeds again the pending marker is cleared.
        secrets.failWrites = false
        XCTAssertEqual(pending.load(), "")
        XCTAssertNil(secrets.storage[SecretStoreMigrator.account])
        XCTAssertFalse(defaults.bool(forKey: SecretStoreMigrator.clearPendingKey))
    }

    func testEmptyLegacyFallbackFromOlderBuildIsTreatedAsClear() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = TestSecretStore()
        secrets.storage[SecretStoreMigrator.account] = "old-secret"
        defaults.set("", forKey: SecretStoreMigrator.account)

        let migrator = SecretStoreMigrator(
            defaults: defaults,
            secretStore: secrets,
            legacyKeychain: TestSecretStore()
        )

        XCTAssertEqual(migrator.load(), "")
        XCTAssertNil(defaults.object(forKey: SecretStoreMigrator.account))
        XCTAssertNil(secrets.storage[SecretStoreMigrator.account])
    }

    // MARK: - Replacement decoding / filtering

    func testReplacementDecodesWithoutID() throws {
        let data = Data(#"[{"from":"a","to":"b"},{"from":"c"}]"#.utf8)
        let rules = try JSONDecoder().decode([Replacement].self, from: data)

        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules[0].from, "a")
        XCTAssertEqual(rules[0].to, "b")
        XCTAssertEqual(rules[1].from, "c")
        XCTAssertEqual(rules[1].to, "")
        XCTAssertNotEqual(rules[0].id, rules[1].id)
    }

    func testReplacementEngineIgnoresWhitespaceOnlyRules() {
        let whitespaceOnly = [
            Replacement(from: " ", to: "X"),
            Replacement(from: "\t\n", to: "Y")
        ]
        XCTAssertTrue(ReplacementEngine.compile(whitespaceOnly).isEmpty)
        XCTAssertEqual(
            ReplacementEngine.apply(
                rules: whitespaceOnly,
                to: "a b\tc",
                voiceCommands: false,
                clipboardProvider: { nil }
            ),
            "a b\tc"
        )

        let mixed = whitespaceOnly + [Replacement(from: "кот", to: "DOG")]
        XCTAssertEqual(
            ReplacementEngine.apply(
                rules: mixed,
                to: "кот и кот",
                voiceCommands: false,
                clipboardProvider: { nil }
            ),
            "DOG и DOG"
        )
    }

    // MARK: - L10n explicit configuration

    func testL10nConfigureLanguage() {
        let previous = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previous }

        L10n.configure(language: .ru)
        XCTAssertEqual(L10n.resolvedLanguage, .ru)
        L10n.configure(language: .en)
        XCTAssertEqual(L10n.resolvedLanguage, .en)
    }

    func testL10nConfigureFromDefaultsUsesV2Language() {
        let previous = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previous }

        let (defaults, _) = makeTestDefaults(self)
        var settings = AppSettings()
        settings.appLanguage = .ru
        XCTAssertTrue(SettingsStore(defaults: defaults).save(settings))
        XCTAssertNil(defaults.object(forKey: "appLanguage"))

        L10n.configure(from: defaults)
        XCTAssertEqual(L10n.resolvedLanguage, .ru)
    }

    func testAppStateInitAppliesV2Language() {
        let previous = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previous }

        let (defaults, _) = makeTestDefaults(self)
        var settings = AppSettings()
        settings.appLanguage = .ru
        XCTAssertTrue(SettingsStore(defaults: defaults).save(settings))

        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        XCTAssertEqual(state.settings.appLanguage, .ru)
        XCTAssertEqual(L10n.resolvedLanguage, .ru)
    }

    // MARK: - CLI arguments

    func testCLIParsesHeadlessActions() throws {
        XCTAssertEqual(try CLIArguments.parse(["--ax-dump"]), .axDump)
        XCTAssertEqual(try CLIArguments.parse(["--model-info"]), .modelInfo)
        XCTAssertEqual(try CLIArguments.parse(["--transcribe", "audio.wav"]), .transcribe(path: "audio.wav"))
        XCTAssertEqual(try CLIArguments.parse(["--insert", "hello"]), .insert(text: "hello"))
        XCTAssertEqual(
            try CLIArguments.parse(["Ruspher", "--insert", "hello"]),
            .insert(text: "hello")
        )
    }

    func testCLIParsesSnapshotDefaultsAndOptions() throws {
        XCTAssertEqual(
            try CLIArguments.parse(["--snapshot", "/tmp/orb.png"]),
            .snapshot(CLIArguments.Snapshot(path: "/tmp/orb.png", mode: "recording", seconds: 3, level: 0))
        )
        XCTAssertEqual(
            try CLIArguments.parse(["--snapshot", "/tmp/orb.png", "message", "2.5", "0.4"]),
            .snapshot(CLIArguments.Snapshot(path: "/tmp/orb.png", mode: "message", seconds: 2.5, level: 0.4))
        )
    }

    func testCLIParsesAllValidPreviewModes() throws {
        for mode in CLIArguments.previewModes {
            XCTAssertEqual(try CLIArguments.parse(["--preview", mode]), .preview(mode: mode))
        }
    }

    func testCLIMissingRequiredValuesThrow() {
        let cases: [([String], String)] = [
            (["--transcribe"], "--transcribe"),
            (["--transcribe", "--insert", "x"], "--transcribe"),
            (["--snapshot"], "--snapshot"),
            (["--insert"], "--insert"),
            (["--preview"], "--preview")
        ]
        for (arguments, flag) in cases {
            XCTAssertThrowsError(try CLIArguments.parse(arguments), "expected error for \(arguments)") { error in
                XCTAssertEqual(error as? CLIArguments.ParseError, .missingValue(flag: flag))
            }
        }
    }

    func testCLIUnknownPreviewModeThrows() {
        XCTAssertThrowsError(try CLIArguments.parse(["--preview", "bogus"])) { error in
            XCTAssertEqual(error as? CLIArguments.ParseError, .unknownPreviewMode("bogus"))
        }
    }

    func testCLIDefaultsToGUIAndErrorMessageIncludesUsage() throws {
        XCTAssertEqual(try CLIArguments.parse([]), .gui)
        XCTAssertEqual(try CLIArguments.parse(["Ruspher"]), .gui)

        let message = CLIArguments.errorMessage(
            for: .missingValue(flag: "--transcribe"),
            program: "Ruspher"
        )
        XCTAssertTrue(message.contains("Usage: Ruspher"))
        XCTAssertTrue(message.contains("--transcribe"))
        XCTAssertTrue(message.contains("missing required value for --transcribe"))
    }

    // MARK: - AppState merging

    func testMergeReplacementsCommitsOnceAndPersists() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        state.settings.replacements = [Replacement(from: "old", to: "Old")]

        let added = state.mergeReplacements([
            Replacement(from: "a", to: "A"),
            Replacement(from: "b", to: "B"),
            Replacement(from: "A", to: "A2")
        ])

        XCTAssertEqual(added, 2)
        XCTAssertEqual(state.settings.replacements.map(\.from), ["old", "a", "b"])
        XCTAssertEqual(state.settings.replacements.map(\.to), ["Old", "A", "B"])

        let reloaded = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        XCTAssertEqual(reloaded.settings.replacements.map(\.from), ["old", "a", "b"])
        XCTAssertEqual(reloaded.settings.replacements.map(\.to), ["Old", "A", "B"])
    }
}
