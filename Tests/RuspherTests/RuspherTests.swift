import AVFoundation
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
            AppState.applyReplacements([], to: "Hello, new line how are you new paragraph Bye", voiceCommands: true),
            "Hello\nhow are you\n\nBye"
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

    // MARK: - Localization Parity

    func testLocalizableStringsHaveFullParityAndMatchingSpecifiers() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let enURL = root.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let ruURL = root.appendingPathComponent("Resources/ru.lproj/Localizable.strings")

        guard let enDict = NSDictionary(contentsOf: enURL) as? [String: String],
              let ruDict = NSDictionary(contentsOf: ruURL) as? [String: String] else {
            XCTFail("Failed to parse Localizable.strings")
            return
        }

        let enKeys = Set(enDict.keys)
        let ruKeys = Set(ruDict.keys)
        XCTAssertEqual(enKeys.subtracting(ruKeys), [], "Missing keys in ru.lproj/Localizable.strings")
        XCTAssertEqual(ruKeys.subtracting(enKeys), [], "Missing keys in en.lproj/Localizable.strings")

        let specRegex = try NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:@|d|f|\\.\\d+f|%)")
        for key in enKeys.intersection(ruKeys) {
            let enValue = enDict[key] ?? ""
            let ruValue = ruDict[key] ?? ""
            let enSpecs = specRegex.matches(in: enValue, range: NSRange(enValue.startIndex..., in: enValue))
                .compactMap { Range($0.range, in: enValue).map { String(enValue[$0]) } }
            let ruSpecs = specRegex.matches(in: ruValue, range: NSRange(ruValue.startIndex..., in: ruValue))
                .compactMap { Range($0.range, in: ruValue).map { String(ruValue[$0]) } }
            XCTAssertEqual(enSpecs, ruSpecs, "Format specifier mismatch for key '\(key)'")
        }

        let enInfo = NSDictionary(contentsOf: root.appendingPathComponent("Resources/en.lproj/InfoPlist.strings")) as? [String: String]
        let ruInfo = NSDictionary(contentsOf: root.appendingPathComponent("Resources/ru.lproj/InfoPlist.strings")) as? [String: String]
        XCTAssertNotNil(enInfo)
        XCTAssertNotNil(ruInfo)
        XCTAssertEqual(Set(enInfo?.keys ?? [:].keys), Set(ruInfo?.keys ?? [:].keys))
    }

    func testPluralizationHelpers() {
        XCTAssertEqual(L10n.pluralDays(1, language: .en), "1 day")
        XCTAssertEqual(L10n.pluralDays(3, language: .en), "3 days")
        XCTAssertEqual(L10n.pluralDays(1, language: .ru), "1 день")
        XCTAssertEqual(L10n.pluralDays(2, language: .ru), "2 дня")
        XCTAssertEqual(L10n.pluralDays(5, language: .ru), "5 дней")
        XCTAssertEqual(L10n.pluralDays(11, language: .ru), "11 дней")

        XCTAssertEqual(L10n.pluralDictations(1, language: .en), "1 dictation")
        XCTAssertEqual(L10n.pluralDictations(4, language: .en), "4 dictations")
        XCTAssertEqual(L10n.pluralDictations(1, language: .ru), "1 диктовка")
        XCTAssertEqual(L10n.pluralDictations(2, language: .ru), "2 диктовки")
        XCTAssertEqual(L10n.pluralDictations(12, language: .ru), "12 диктовок")
    }

    // MARK: - Audio Resampling & Multichannel Downmix

    func testAudioResamplerDownmixesMultichannelBuffer() {
        var ch0: [Float] = [0.0, 0.0, 0.0, 0.0]
        var ch1: [Float] = [1.0, 0.5, -0.5, -1.0]
        var mono: [Float] = []

        ch0.withUnsafeMutableBufferPointer { p0 in
            ch1.withUnsafeMutableBufferPointer { p1 in
                var ptrs = [p0.baseAddress!, p1.baseAddress!]
                ptrs.withUnsafeMutableBufferPointer { arrayPtr in
                    AudioResampler.downmixToMono(
                        channels: arrayPtr.baseAddress!,
                        channelCount: 2,
                        frameCount: 4,
                        into: &mono
                    )
                }
            }
        }

        XCTAssertEqual(mono, [0.5, 0.25, -0.25, -0.5])
    }

    func testAudioResamplerThrowsOnInvalidRatesAndMatchesLength() throws {
        XCTAssertThrowsError(try AudioResampler.resample([0.1, 0.2], from: 0, to: 16_000))

        // 0.5s sine wave at 48 kHz -> ~8000 samples at 16 kHz.
        let sourceRate = 48_000.0
        let count = 24_000
        let input = (0..<count).map { Float(sin(2.0 * .pi * 440.0 * Double($0) / sourceRate)) }
        let resampled = try AudioResampler.resample(input, from: sourceRate, to: 16_000)
        XCTAssertGreaterThan(resampled.count, 7_900)
        XCTAssertLessThan(resampled.count, 8_100)

        let passthrough = try AudioResampler.resample([0.1, 0.2, 0.3], from: 16_000, to: 16_000)
        XCTAssertEqual(passthrough, [0.1, 0.2, 0.3])
    }

    func testStreamingAudioResamplerMatchesChunkedDuration() throws {
        let stream = try StreamingAudioResampler(sourceRate: 48_000, targetRate: 16_000, maxDurationSeconds: 10)
        let chunk = [Float](repeating: 0.25, count: 2_048)
        for _ in 0..<12 {
            stream.append(monoChunk: chunk)
        }
        let output = try stream.finish()
        let expected = Int(Double(2_048 * 12) * (16_000.0 / 48_000.0))
        XCTAssertGreaterThan(output.count, expected - 128)
        XCTAssertLessThan(output.count, expected + 128)
        XCTAssertEqual(stream.inputFramesProcessed, 2_048 * 12)
    }

    // MARK: - History Aggregates & Stats

    func testHistoryAggregatesSurviveCapAndSeedLegacyHistory() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-history-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!

        let store = HistoryStore(directory: dir, limit: 2)
        store.add(text: "one two three", appName: "Slack", duration: 2.0, date: yesterday)
        store.add(text: "four five six seven eight", appName: "Telegram", duration: 4.0, date: now)
        store.add(text: "nine ten", appName: "Slack", duration: 1.5, date: now)

        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.aggregates.totalCount, 3)
        XCTAssertEqual(store.aggregates.totalWords, 10)
        XCTAssertEqual(store.aggregates.longestDictationWords, 5)

        store.flush()
        let reloaded = HistoryStore(directory: dir, limit: 2)
        let stats = DictationStats.compute(from: reloaded.aggregates, now: now, calendar: calendar)
        XCTAssertEqual(stats.totalCount, 3)
        XCTAssertEqual(stats.totalWords, 10)
        XCTAssertEqual(stats.todayCount, 2)
        XCTAssertEqual(stats.todayWords, 7)
        XCTAssertEqual(stats.streakDays, 2)
        XCTAssertEqual(stats.bestDayWords, 7)
        XCTAssertEqual(stats.topApps.first?.name, "Slack")
        XCTAssertEqual(stats.topApps.first?.words, 5)

        reloaded.clear(resetStats: false)
        XCTAssertTrue(reloaded.entries.isEmpty)
        XCTAssertEqual(reloaded.aggregates.totalCount, 3)
    }

    // MARK: - HotkeyMonitor State Machine

    func testHotkeyMonitorHoldDoubleTapAndUpgrade() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onTranslatePress = { events.append("translatePress") }
        monitor.onUpgradeToTranslate = { events.append("upgrade") }
        monitor.onRelease = { events.append("release") }
        monitor.onHandsFreeLock = { events.append("lock") }

        let t0 = Date(timeIntervalSince1970: 1_000)

        // Simple hold and release
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.6))
        XCTAssertEqual(events, ["press", "release"])

        // Upgrade mid-recording by pressing Shift while holding trigger key
        events.removeAll()
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(2.0))
        monitor.processFlagsChange(keyCode: 56, modifierFlags: [.option, .shift], now: t0.addingTimeInterval(2.2))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.shift], now: t0.addingTimeInterval(2.8))
        XCTAssertEqual(events, ["press", "upgrade", "release"])

        // Double-tap engages hands-free lock; next tap stops immediately
        events.removeAll()
        let t1 = t0.addingTimeInterval(5.0)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t1)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t1.addingTimeInterval(0.1))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t1.addingTimeInterval(0.25))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t1.addingTimeInterval(0.35))
        // Should still be locked (no release yet)
        XCTAssertEqual(events, ["press", "release", "press", "lock"])
        // Single tap stops locked dictation
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t1.addingTimeInterval(2.0))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t1.addingTimeInterval(2.1))
        XCTAssertEqual(events, ["press", "release", "press", "lock", "release"])
    }

    // MARK: - Custom Model URL Validation

    func testAddCustomModelRequiresHTTPSAndAvoidsBuiltInCollision() throws {
        let suiteName = "dev.ruspher.modeltests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ModelManager(defaults: defaults)
        XCTAssertThrowsError(try manager.addCustomModel(name: "Insecure", urlString: "http://example.com/model.gguf"))

        let builtInName = ModelPreset.builtIn[0].fileName
        let custom = try manager.addCustomModel(
            name: "Custom GigaAM",
            urlString: "https://example.com/fork/\(builtInName)"
        )
        XCTAssertNotEqual(custom.fileName, builtInName)
        XCTAssertTrue(custom.fileName.hasSuffix(builtInName))
    }

    // MARK: - Translator Reasoning Tag Stripping

    func testStripReasoningAndWhitespace() {
        XCTAssertEqual(
            TranslatorService.stripReasoningAndWhitespace("<think>internal notes</think>\n  Hello world  "),
            "Hello world"
        )
        XCTAssertEqual(
            TranslatorService.stripReasoningAndWhitespace("  Привет <think>unfinished"),
            "Привет"
        )
    }

    // MARK: - Quick History Filtering

    func testQuickHistoryFilterMatchesTextOriginalAndAppName() {
        let now = Date()
        let entries = [
            HistoryEntry(date: now, text: "Hello world", appName: "Slack", duration: 1.0, originalText: "Привет мир", translationPair: "RU → EN"),
            HistoryEntry(date: now, text: "Check pull request", appName: "Xcode", duration: 2.0),
            HistoryEntry(date: now, text: "Meeting at three", appName: "Telegram", duration: 1.5)
        ]

        XCTAssertEqual(QuickHistoryModel.filter(entries: entries, query: "", emptyLimit: 2).count, 2)
        XCTAssertEqual(QuickHistoryModel.filter(entries: entries, query: "привет").map(\.appName), ["Slack"])
        XCTAssertEqual(QuickHistoryModel.filter(entries: entries, query: "xcode").map(\.text), ["Check pull request"])
        XCTAssertEqual(QuickHistoryModel.filter(entries: entries, query: "meeting").count, 1)
        XCTAssertTrue(QuickHistoryModel.filter(entries: entries, query: "nonexistent").isEmpty)
    }

    // MARK: - Chord Interrupt, Insecure HTTP Check, Dictionary Merge, Overlay Level

    func testHotkeyMonitorChordInterruptCancelsAndIgnoresRelease() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .leftOption

        var presses = 0
        var releases = 0
        var interrupts = 0
        monitor.onPress = { presses += 1 }
        monitor.onRelease = { releases += 1 }
        monitor.onChordInterrupt = { interrupts += 1 }

        let t0 = Date(timeIntervalSince1970: 1000)
        // User holds Left Option and presses Left Arrow (123) within 0.08s
        monitor.processFlagsChange(keyCode: TriggerKey.leftOption.keyCode, modifierFlags: [.option], now: t0)
        let consumed = monitor.processKeyDown(keyCode: 123, now: t0.addingTimeInterval(0.08))
        monitor.processFlagsChange(keyCode: TriggerKey.leftOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.16))

        XCTAssertFalse(consumed)
        XCTAssertEqual(presses, 1)
        XCTAssertEqual(interrupts, 1)
        XCTAssertEqual(releases, 0)
    }

    func testInsecureRemoteEndpointDetection() {
        XCTAssertFalse(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "http://localhost:11434/v1/chat/completions",
            apiKey: "secret"
        ))
        XCTAssertFalse(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "http://127.0.0.1:8080/v1/chat/completions",
            apiKey: "secret"
        ))
        XCTAssertFalse(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "http://macbook.local:11434/v1/chat/completions",
            apiKey: "secret"
        ))
        XCTAssertFalse(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "https://api.example.com/v1/chat/completions",
            apiKey: "secret"
        ))
        XCTAssertFalse(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "http://api.example.com/v1/chat/completions",
            apiKey: ""
        ))
        XCTAssertTrue(TranslatorService.isInsecureRemoteEndpoint(
            endpoint: "http://api.example.com/v1/chat/completions",
            apiKey: "sk-123"
        ))
    }

    func testMergeReplacementsDeduplicatesCaseInsensitively() {
        let suiteName = "dev.ruspher.dicttests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(defaults: defaults, secretStore: InMemorySecretStore(), loadInputDevices: false)
        state.settings.replacements = [Replacement(from: "гитхаб", to: "GitHub")]

        let added = state.mergeReplacements([
            Replacement(from: "ГитХаб", to: "GitHubDuplicate"),
            Replacement(from: "   ", to: "Blank"),
            Replacement(from: "кубернетес", to: "Kubernetes"),
            Replacement(from: "КУБЕРНЕТЕС", to: "K8s")
        ])

        XCTAssertEqual(added, 1)
        XCTAssertEqual(state.settings.replacements.count, 2)
        XCTAssertEqual(state.settings.replacements.last?.to, "Kubernetes")
    }

    func testOverlayModelPushLevelSmoothsClampsAndResets() {
        let model = OverlayModel()
        model.pushLevel(1.5)
        XCTAssertEqual(model.currentLevel, 1.0, accuracy: 0.0001)
        model.pushLevel(0)
        XCTAssertEqual(model.currentLevel, 0.72, accuracy: 0.0001)
        model.resetLevels()
        XCTAssertEqual(model.currentLevel, 0)
    }

    func testSmartCaseProtectedTermRequiresWordBoundary() {
        XCTAssertEqual(
            TextInserter.applySmartCase("Go, let's ship", precedingNonSpace: "а", protectedTerms: ["Go"]),
            "Go, let's ship"
        )
        XCTAssertEqual(
            TextInserter.applySmartCase("Go", precedingNonSpace: "а", protectedTerms: ["Go"]),
            "Go"
        )
        XCTAssertEqual(
            TextInserter.applySmartCase("Good morning", precedingNonSpace: "а", protectedTerms: ["Go"]),
            "good morning"
        )
        XCTAssertEqual(
            TextInserter.applySmartCase("Visual Studio Code", precedingNonSpace: "а", protectedTerms: ["Visual Studio"]),
            "Visual Studio Code"
        )
    }

    func testAudioFileLoadStreamsAndRespectsCancellation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let wavURL = dir.appendingPathComponent("stereo48k.wav")
        let sourceRate = 48_000.0
        let totalFrames = AVAudioFrameCount(48_000) // 1.0 s
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 2, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: wavURL, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames)!
            buffer.frameLength = totalFrames
            for i in 0..<Int(totalFrames) {
                let sample = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / sourceRate) * 0.25)
                buffer.floatChannelData![0][i] = sample
                buffer.floatChannelData![1][i] = sample
            }
            try file.write(from: buffer)
        }

        let resampled = try AudioFile.load(url: wavURL)
        XCTAssertEqual(Double(resampled.count), 16_000.0, accuracy: 200.0)

        let flag = CancellationFlag()
        flag.cancel()
        XCTAssertThrowsError(try AudioFile.load(url: wavURL, shouldCancel: { flag.isCancelled })) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testAudioFileSplitIntoChunksPrefersQuietBoundary() {
        let sampleRate = 16_000.0
        var samples = [Float](repeating: 0.5, count: Int(sampleRate * 12))
        // Carve a silent window between 8.2 s and 8.8 s inside the trailing search tail.
        let silentStart = Int(sampleRate * 8.2)
        let silentEnd = Int(sampleRate * 8.8)
        for i in silentStart..<silentEnd {
            samples[i] = 0
        }

        let chunks = AudioFile.splitIntoChunks(
            samples,
            sampleRate: sampleRate,
            maxChunkSeconds: 10,
            searchTailSeconds: 3
        )
        XCTAssertEqual(chunks.count, 2)
        let splitPoint = chunks[0].count
        XCTAssertGreaterThanOrEqual(splitPoint, silentStart)
        XCTAssertLessThanOrEqual(splitPoint, silentEnd)
    }

    func testTranscriptionEngineOptimalThreadCountIsBounded() {
        let count = TranscriptionEngine.optimalThreadCount()
        XCTAssertGreaterThanOrEqual(count, 2)
        XCTAssertLessThanOrEqual(count, 8)
    }

    func testImportLocalModelRejectsTinyFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tinyURL = dir.appendingPathComponent("tiny.gguf")
        try (Data("GGUF".utf8) + Data(repeating: 0, count: 60)).write(to: tinyURL)

        let suiteName = "dev.ruspher.modeltests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = ModelManager(defaults: defaults)

        XCTAssertThrowsError(try manager.importLocalModel(from: tinyURL)) { error in
            guard case ModelManagerError.fileTooSmall = error else {
                XCTFail("Expected fileTooSmall, got \(error)")
                return
            }
        }
    }

    func testTranslatorMissingModelUsesDedicatedErrorCase() {
        let err = TranslatorError.missingModel
        XCTAssertEqual(err, .missingModel)
        XCTAssertFalse((err.errorDescription ?? "").isEmpty)
    }

    func testSnippetPlaceholdersExpandDatesTimeAndClipboardLazily() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 18
        components.hour = 9
        components.minute = 5
        let fixedDate = Calendar.current.date(from: components)!

        var clipboardCalls = 0
        let rules = [
            Replacement(from: "штамп", to: "{iso_date} {time}"),
            Replacement(from: "из буфера", to: "Ref: {clipboard}\\nDone: {datetime}")
        ]

        // Unrelated dictation must not read the clipboard.
        let untouched = AppState.applyReplacements(
            rules,
            to: "привет мир",
            voiceCommands: false,
            now: fixedDate,
            clipboardProvider: {
                clipboardCalls += 1
                return "SECRET"
            }
        )
        XCTAssertEqual(untouched, "привет мир")
        XCTAssertEqual(clipboardCalls, 0)

        let stamped = AppState.applyReplacements(
            rules,
            to: "ставлю штамп",
            voiceCommands: false,
            now: fixedDate,
            clipboardProvider: {
                clipboardCalls += 1
                return "SECRET"
            }
        )
        XCTAssertEqual(stamped, "ставлю 2026-12-18 09:05")
        XCTAssertEqual(clipboardCalls, 0)

        let withClip = AppState.applyReplacements(
            rules,
            to: "вставь из буфера",
            voiceCommands: false,
            now: fixedDate,
            clipboardProvider: {
                clipboardCalls += 1
                return "https://example.com"
            }
        )
        XCTAssertEqual(withClip, "вставь Ref: https://example.com\nDone: 2026-12-18 09:05")
        XCTAssertEqual(clipboardCalls, 1)
    }

    func testTextInserterDetectsTerminalBundleIDs() {
        XCTAssertTrue(TextInserter.isTerminalApp(bundleID: "com.apple.Terminal"))
        XCTAssertTrue(TextInserter.isTerminalApp(bundleID: "com.googlecode.iterm2"))
        XCTAssertTrue(TextInserter.isTerminalApp(bundleID: "dev.warp.Warp-Stable"))
        XCTAssertTrue(TextInserter.isTerminalApp(bundleID: "com.mitchellh.ghostty"))
        XCTAssertFalse(TextInserter.isTerminalApp(bundleID: "com.apple.Safari"))
        XCTAssertFalse(TextInserter.isTerminalApp(bundleID: "ru.keepcoder.Telegram"))
        XCTAssertFalse(TextInserter.isTerminalApp(bundleID: nil))
    }

    func testGlobalHotkeyIDsAreUnique() {
        let ids: [UInt32] = [
            GlobalHotkey.toggleDictationID,
            GlobalHotkey.pasteLastID,
            GlobalHotkey.quickHistoryID,
            GlobalHotkey.translateDictationID,
            GlobalHotkey.commandModeID,
            GlobalHotkey.scratchpadID
        ]
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testCrashRecoveryStoreSavesLoadsAndClears() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CrashRecoveryStore(directory: dir)
        XCTAssertFalse(store.hasPendingClip)

        let samples: [Float] = [0.1, -0.2, 0.3, -0.4, 0.5]
        store.save(samples16k: samples, duration: 2.5, appName: "Telegram")
        store.flush()
        XCTAssertTrue(store.hasPendingClip)

        let recovered = store.loadPending()
        XCTAssertNotNil(recovered)
        XCTAssertEqual(recovered?.metadata.appName, "Telegram")
        XCTAssertEqual(recovered?.metadata.duration ?? 0, 2.5, accuracy: 0.001)
        XCTAssertEqual(recovered?.samples16k, samples)

        store.clear()
        store.flush()
        XCTAssertFalse(store.hasPendingClip)
        XCTAssertNil(store.loadPending())
    }

    func testScratchpadModelPersistsAndCountsWords() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-scratchpad-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = ScratchpadModel(directory: dir)
        model.text = "Привет мир\nтест"
        XCTAssertEqual(model.wordCount, 3)
        model.flush()

        let reloaded = ScratchpadModel(directory: dir)
        XCTAssertEqual(reloaded.text, "Привет мир\nтест")
        reloaded.clear()
        reloaded.flush()
        XCTAssertEqual(ScratchpadModel(directory: dir).text, "")
    }

    func testAppProfileTrailingPeriodRule() {
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Привет, как дела.", strip: true), "Привет, как дела")
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Привет, как дела.", strip: false), "Привет, как дела.")
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Ну ладно...", strip: true), "Ну ладно...")
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Первая. Вторая.", strip: true), "Первая. Вторая.")
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Строка 1\nСтрока 2.", strip: true), "Строка 1\nСтрока 2.")
        XCTAssertEqual(AppProfile.applyTrailingPeriodRule("Круто!", strip: true), "Круто!")
    }

    func testAppStateProfilesPersistenceAndEffectiveFormatting() {
        let suiteName = "dev.ruspher.profiletests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(defaults: defaults, secretStore: InMemorySecretStore(), loadInputDevices: false)
        state.settings.polishLevel = .light
        state.settings.polishStyle = .work

        let addedFirst = state.addStarterAppProfiles()
        XCTAssertGreaterThan(addedFirst, 0)
        XCTAssertEqual(state.addStarterAppProfiles(), 0)

        let telegram = state.effectiveFormatting(for: "ru.keepcoder.Telegram")
        XCTAssertEqual(telegram.polishStyle, .casual)
        XCTAssertTrue(telegram.stripTrailingPeriod)

        let unknown = state.effectiveFormatting(for: "com.example.Unknown")
        XCTAssertEqual(unknown.polishLevel, .light)
        XCTAssertEqual(unknown.polishStyle, .work)
        XCTAssertFalse(unknown.stripTrailingPeriod)
    }
}
