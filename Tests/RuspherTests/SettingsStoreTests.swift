import Foundation
import XCTest
@testable import Ruspher

final class SettingsStoreTests: XCTestCase {
    func testSettingsStoreDefaultsWhenEmpty() {
        let (defaults, _) = makeTestDefaults(self)
        let settings = SettingsStore(defaults: defaults).load()

        XCTAssertEqual(settings, AppSettings())
        XCTAssertEqual(settings.replacements, Replacement.defaults)
        XCTAssertEqual(settings.appLanguage, .system)
        XCTAssertEqual(settings.translatorSourceLang, .ru)
        XCTAssertEqual(settings.translatorTargetLang, .en)
        XCTAssertEqual(settings.polishLevel, .off)
    }

    func testSettingsStoreMigratesLegacyKeys() throws {
        let (defaults, _) = makeTestDefaults(self)

        defaults.set("en", forKey: "appLanguage")
        let legacyReplacements = [Replacement(from: "ага", to: "Aha")]
        defaults.set(try JSONEncoder().encode(legacyReplacements), forKey: "replacements")
        defaults.set(false, forKey: "playSound")
        defaults.set(false, forKey: "autoSpace")
        defaults.set(false, forKey: "smartCase")
        defaults.set(false, forKey: "voiceCommands")
        defaults.set(false, forKey: "duckAudio")
        defaults.set("leftOption", forKey: "triggerKey")
        defaults.set("some-uid", forKey: "inputDeviceUID")
        defaults.set(false, forKey: "translatorEnabled")
        defaults.set("ollama", forKey: "translatorBackend")
        defaults.set("en", forKey: "translatorSourceLang")
        defaults.set("de", forKey: "translatorTargetLang")
        defaults.set("http://example.test/v1", forKey: "translatorEndpoint")
        defaults.set("custom-model", forKey: "translatorModel")
        defaults.set("clean", forKey: "polishLevel")
        defaults.set("email", forKey: "polishStyle")
        let profiles = [AppProfile(bundleID: "com.example.app", appName: "Example", polishLevel: .light)]
        defaults.set(try JSONEncoder().encode(profiles), forKey: "appProfiles")

        let store = SettingsStore(defaults: defaults)
        let settings = store.load()

        XCTAssertEqual(settings.appLanguage, .en)
        XCTAssertEqual(settings.replacements, legacyReplacements)
        XCTAssertFalse(settings.playSound)
        XCTAssertFalse(settings.autoSpace)
        XCTAssertFalse(settings.smartCase)
        XCTAssertFalse(settings.voiceCommands)
        XCTAssertFalse(settings.duckAudio)
        XCTAssertEqual(settings.triggerKey, .leftOption)
        XCTAssertEqual(settings.inputDeviceUID, "some-uid")
        XCTAssertFalse(settings.translatorEnabled)
        XCTAssertEqual(settings.translatorBackend, .ollama)
        XCTAssertEqual(settings.translatorSourceLang, .en)
        XCTAssertEqual(settings.translatorTargetLang, .de)
        XCTAssertEqual(settings.translatorEndpoint, "http://example.test/v1")
        XCTAssertEqual(settings.translatorModel, "custom-model")
        XCTAssertEqual(settings.polishLevel, .clean)
        XCTAssertEqual(settings.polishStyle, .email)
        XCTAssertEqual(settings.appProfiles, profiles)

        // v2 slot written, legacy keys removed.
        XCTAssertNotNil(defaults.data(forKey: SettingsStore.storageKey))
        for key in SettingsStore.legacyKeys {
            XCTAssertNil(defaults.object(forKey: key), "legacy key \(key) should be removed after migration")
        }
    }

    func testSettingsStoreRoundTrip() {
        let (defaults, _) = makeTestDefaults(self)
        let store = SettingsStore(defaults: defaults)

        var settings = AppSettings()
        settings.appLanguage = .en
        settings.playSound = false
        settings.triggerKey = .fn
        settings.translatorBackend = .ollama
        settings.translatorSourceLang = .ja
        settings.translatorTargetLang = .ru
        settings.polishLevel = .clean
        settings.polishStyle = .work
        settings.replacements = [Replacement(from: "x", to: "y")]
        settings.appProfiles = [AppProfile(bundleID: "com.test", appName: "Test")]
        store.save(settings)

        let loaded = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(loaded, settings)
    }

    func testSettingsStorePrefersV2SlotOverLegacyKeys() {
        let (defaults, _) = makeTestDefaults(self)
        let store = SettingsStore(defaults: defaults)

        var settings = AppSettings()
        settings.playSound = false
        store.save(settings)

        // Stale legacy key (e.g. from an older build) must not override the v2 slot.
        defaults.set(true, forKey: "playSound")

        let loaded = SettingsStore(defaults: defaults).load()
        XCTAssertFalse(loaded.playSound)
    }

    func testAppStatePersistsSettingsToSingleSlot() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)

        state.settings.playSound = false
        state.settings.appLanguage = .en
        state.settings.replacements = [Replacement(from: "тест", to: "Test")]

        XCTAssertNotNil(defaults.data(forKey: SettingsStore.storageKey))
        XCTAssertNil(defaults.object(forKey: "playSound"))
        XCTAssertNil(defaults.object(forKey: "appLanguage"))

        let reloaded = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        XCTAssertFalse(reloaded.settings.playSound)
        XCTAssertEqual(reloaded.settings.appLanguage, .en)
        XCTAssertEqual(reloaded.settings.replacements.map { "\($0.from)=\($0.to)" }, ["тест=Test"])
    }

    func testAppStateAppLanguageUpdatesLocalization() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        state.settings.appLanguage = .en
        XCTAssertEqual(L10n.resolvedLanguage, .en)
        state.settings.appLanguage = .ru
        XCTAssertEqual(L10n.resolvedLanguage, .ru)

        // Restore global override so other tests see a predictable language.
        L10n.overrideLanguage = .system
    }

    func testSecretStoreMigratorMigratesLegacyPlaintextKey() {
        let (defaults, _) = makeTestDefaults(self)
        let secrets = TestSecretStore()
        defaults.set("legacy", forKey: SecretStoreMigrator.account)

        let migrator = SecretStoreMigrator(defaults: defaults, secretStore: secrets)
        XCTAssertEqual(migrator.load(), "legacy")
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "legacy")
        XCTAssertNil(defaults.object(forKey: SecretStoreMigrator.account))

        migrator.save("rotated")
        XCTAssertEqual(secrets.storage[SecretStoreMigrator.account], "rotated")
        XCTAssertNil(defaults.object(forKey: SecretStoreMigrator.account))
    }
}
