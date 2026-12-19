import CoreGraphics
import CryptoKit
import Foundation
import XCTest
@testable import Ruspher

private final class InMemorySecretStore: SecretStoring {
    var storage: [String: String] = [:]
    var shouldFailSet = false

    func get(account: String) -> String? {
        storage[account]
    }

    func set(_ value: String, account: String) -> Bool {
        if shouldFailSet { return false }
        if value.isEmpty {
            storage.removeValue(forKey: account)
        } else {
            storage[account] = value
        }
        return true
    }

    func delete(account: String) -> Bool {
        storage.removeValue(forKey: account)
        return true
    }
}

final class RuspherTests: XCTestCase {
    // MARK: - Replacements & Voice Commands

    func testApplyReplacementsWordBoundariesAndCase() {
        let rules = [
            Replacement(from: "гитхаб", to: "GitHub"),
            Replacement(from: "кубернетес", to: "Kubernetes"),
            Replacement(from: "подпись", to: "С уважением,\\nВадим")
        ]

        let input = "Открой ГИТХАБ и проверь кубернетес. подпись"
        let output = AppState.applyReplacements(rules, to: input, voiceCommands: true)
        XCTAssertEqual(output, "Открой GitHub и проверь Kubernetes. С уважением,\nВадим")
    }

    func testApplyReplacementsDoesNotMatchInsideWord() {
        let rules = [Replacement(from: "кот", to: "DOG")]
        XCTAssertEqual(AppState.applyReplacements(rules, to: "котофей и кот", voiceCommands: false), "котофей и DOG")
    }

    func testVoiceCommands() {
        XCTAssertEqual(
            AppState.applyReplacements([], to: "Привет, новая строка как дела новый абзац Пока", voiceCommands: true),
            "Привет\nкак дела\n\nПока"
        )
        XCTAssertEqual(
            AppState.applyReplacements([], to: "Привет, новая строка как дела", voiceCommands: false),
            "Привет, новая строка как дела"
        )
    }

    // MARK: - Keychain Migration in AppState

    func testTranslatorAPIKeyMigratesFromUserDefaultsToSecretStore() {
        let suiteName = "dev.ruspher.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("legacy-secret-123", forKey: "translatorAPIKey")
        let secrets = InMemorySecretStore()

        let state = AppState(defaults: defaults, secretStore: secrets, loadInputDevices: false)
        XCTAssertEqual(state.translatorAPIKey, "legacy-secret-123")
        XCTAssertEqual(secrets.storage["translatorAPIKey"], "legacy-secret-123")
        XCTAssertNil(defaults.object(forKey: "translatorAPIKey"))

        state.translatorAPIKey = "rotated-secret-456"
        XCTAssertEqual(secrets.storage["translatorAPIKey"], "rotated-secret-456")
        XCTAssertNil(defaults.object(forKey: "translatorAPIKey"))

        state.translatorAPIKey = ""
        XCTAssertNil(secrets.storage["translatorAPIKey"])
    }

    func testTranslatorAPIKeyKeepsFallbackWhenSecretStoreFails() {
        let suiteName = "dev.ruspher.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let secrets = InMemorySecretStore()
        secrets.shouldFailSet = true

        let state = AppState(defaults: defaults, secretStore: secrets, loadInputDevices: false)
        state.translatorAPIKey = "fallback-key"
        XCTAssertEqual(defaults.string(forKey: "translatorAPIKey"), "fallback-key")
    }

    // MARK: - Smart Case

    func testSmartCaseLowercasesMidSentence() {
        XCTAssertEqual(TextInserter.applySmartCase("Привет мир", precedingNonSpace: "а"), "привет мир")
        XCTAssertEqual(TextInserter.applySmartCase("Hello world", precedingNonSpace: ","), "hello world")
    }

    func testSmartCasePreservesSentenceStart() {
        for ender: Character in [".", "!", "?", "…", ":", "\n", "\r"] {
            XCTAssertEqual(TextInserter.applySmartCase("Привет", precedingNonSpace: ender), "Привет")
        }
        XCTAssertEqual(TextInserter.applySmartCase("Привет", precedingNonSpace: nil), "Привет")
    }

    func testSmartCasePreservesAcronymsEnglishIAndProtectedTerms() {
        XCTAssertEqual(TextInserter.applySmartCase("API работает", precedingNonSpace: "и"), "API работает")
        XCTAssertEqual(TextInserter.applySmartCase("GitHub Actions", precedingNonSpace: "в"), "GitHub Actions")
        XCTAssertEqual(TextInserter.applySmartCase("I'm ready", precedingNonSpace: "d"), "I'm ready")
        XCTAssertEqual(
            TextInserter.applySmartCase("Москва классная", precedingNonSpace: "в", protectedTerms: ["Москва"]),
            "Москва классная"
        )
    }

    // MARK: - Auto Space

    func testAutoSpaceInsertionAndPunctuation() {
        XCTAssertEqual(TextInserter.applyAutoSpace("мир", preceding: "т", following: nil), " мир")
        XCTAssertEqual(TextInserter.applyAutoSpace("мир", preceding: " ", following: nil), "мир")
        XCTAssertEqual(TextInserter.applyAutoSpace("мир", preceding: "(", following: nil), "мир")
        XCTAssertEqual(TextInserter.applyAutoSpace(", привет", preceding: "а", following: nil), ", привет")
        XCTAssertEqual(TextInserter.applyAutoSpace("привет", preceding: nil, following: "м"), "привет ")
        XCTAssertEqual(TextInserter.applyAutoSpace("привет", preceding: nil, following: "."), "привет")
    }

    // MARK: - CaretLocator Coordinate Conversion

    func testCocoaRectConvertsPrimaryAndSecondaryDisplays() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let screens = [primary, secondary]

        let axPrimary = CGRect(x: 100, y: 200, width: 2, height: 20)
        XCTAssertEqual(
            CaretLocator.cocoaRect(fromAX: axPrimary, screenFrames: screens),
            CGRect(x: 100, y: 680, width: 2, height: 20)
        )

        let axSecondary = CGRect(x: 1500, y: 100, width: 2, height: 18)
        XCTAssertEqual(
            CaretLocator.cocoaRect(fromAX: axSecondary, screenFrames: screens),
            CGRect(x: 1500, y: 782, width: 2, height: 18)
        )

        let offScreen = CGRect(x: 5000, y: 5000, width: 2, height: 20)
        XCTAssertNil(CaretLocator.cocoaRect(fromAX: offScreen, screenFrames: screens))
    }

    // MARK: - UpdateChecker SemVer

    func testUpdateCheckerVersionComparison() {
        XCTAssertTrue(UpdateChecker.isVersion("0.4.1", newerThan: "0.4.0"))
        XCTAssertTrue(UpdateChecker.isVersion("1.0", newerThan: "0.9.9"))
        XCTAssertFalse(UpdateChecker.isVersion("0.4.0", newerThan: "0.4.0"))
        XCTAssertFalse(UpdateChecker.isVersion("0.4", newerThan: "0.4.0"))
        XCTAssertFalse(UpdateChecker.isVersion("0.3.9", newerThan: "0.4.0"))
    }

    // MARK: - Model Integrity Verification

    func testVerifyModelFileChecksGGUFHeaderAndSHA256() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let validURL = dir.appendingPathComponent("valid.gguf")
        let validData = Data("GGUF".utf8) + Data(repeating: 0x01, count: 64)
        try validData.write(to: validURL)
        let validHash = SHA256.hash(data: validData).map { String(format: "%02x", $0) }.joined()

        XCTAssertNoThrow(
            try ModelManager.verifyModelFile(at: validURL, fileName: "valid.gguf", expectedSHA256: validHash, minBytes: 10)
        )
        XCTAssertThrowsError(
            try ModelManager.verifyModelFile(at: validURL, fileName: "valid.gguf", expectedSHA256: "deadbeef", minBytes: 10)
        )
        XCTAssertThrowsError(
            try ModelManager.verifyModelFile(at: validURL, fileName: "valid.gguf", expectedSHA256: nil, minBytes: 1000)
        )

        let badURL = dir.appendingPathComponent("error.gguf")
        try Data("<html>404 Not Found</html>".utf8).write(to: badURL)
        XCTAssertThrowsError(
            try ModelManager.verifyModelFile(at: badURL, fileName: "error.gguf", expectedSHA256: nil, minBytes: 5)
        )
    }
}
