import Foundation
import XCTest
@testable import Ruspher

final class TextProcessingTests: XCTestCase {
    func testTextProcessorUsesRulesAndVoiceCommands() {
        let processor = TextProcessor(
            rules: [Replacement(from: "кот", to: "DOG")],
            voiceCommands: true
        )
        XCTAssertEqual(
            processor.apply(to: "котофей и кот, новая строка пока", clipboardProvider: { nil }),
            "котофей и DOG\nпока"
        )
    }

    func testTextProcessorReflectsNewRulesWithoutState() {
        let first = TextProcessor(rules: [Replacement(from: "a", to: "1")], voiceCommands: false)
        let second = TextProcessor(rules: [Replacement(from: "a", to: "2")], voiceCommands: false)
        XCTAssertEqual(first.apply(to: "a", clipboardProvider: { nil }), "1")
        XCTAssertEqual(second.apply(to: "a", clipboardProvider: { nil }), "2")
    }

    func testReplacementEngineAppliesRulesSequentially() {
        let rules = [
            Replacement(from: "a", to: "b"),
            Replacement(from: "b", to: "c")
        ]
        XCTAssertEqual(ReplacementEngine.apply(rules: rules, to: "a", voiceCommands: false), "c")
    }

    func testReplacementEngineMatchesWordBoundaries() {
        let rules = [Replacement(from: "кот", to: "DOG")]
        XCTAssertEqual(ReplacementEngine.apply(rules: rules, to: "кот и котик", voiceCommands: false), "DOG и котик")
    }

    func testProtectedCapitalizedTerms() {
        let processor = TextProcessor(
            rules: [
                Replacement(from: "gh", to: "GitHub"),
                Replacement(from: "lower", to: "kubernetes"),
                Replacement(from: "empty", to: "   ")
            ],
            voiceCommands: false
        )
        XCTAssertEqual(processor.protectedCapitalizedTerms, ["GitHub"])
    }

    func testAppStateProcessorRecompilesWhenSettingsChange() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)

        state.settings.replacements = [Replacement(from: "кот", to: "DOG")]
        state.settings.voiceCommands = false
        XCTAssertEqual(state.applyReplacements(to: "кот, новая строка", clipboardProvider: { nil }), "DOG, новая строка")
        XCTAssertEqual(state.protectedCapitalizedTerms, ["DOG"])

        state.settings.replacements = [Replacement(from: "кот", to: "CAT")]
        XCTAssertEqual(state.applyReplacements(to: "кот", clipboardProvider: { nil }), "CAT")
    }

    func testAppStateMergeReplacementsDeduplicates() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        state.settings.replacements = []

        let added = state.mergeReplacements([
            Replacement(from: " kot ", to: "DOG"),
            Replacement(from: "KOT", to: "IGNORED"),
            Replacement(from: "   ", to: "blank"),
            Replacement(from: "cat", to: "CAT")
        ])

        XCTAssertEqual(added, 2)
        XCTAssertEqual(state.settings.replacements.map(\.from), ["kot", "cat"])
    }

    func testEffectiveFormattingUsesProfileOrSettingsFallback() {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        state.settings.polishLevel = .light
        state.settings.polishStyle = .work
        state.settings.appProfiles = [
            AppProfile(
                bundleID: "ru.keepcoder.Telegram",
                appName: "Telegram",
                polishLevel: .off,
                polishStyle: .casual,
                autoSpace: true,
                smartCase: true,
                stripTrailingPeriod: true
            )
        ]

        let telegram = state.effectiveFormatting(for: "ru.keepcoder.Telegram")
        XCTAssertEqual(telegram.polishStyle, .casual)
        XCTAssertTrue(telegram.stripTrailingPeriod)
        XCTAssertTrue(telegram.autoSpace)

        let unknown = state.effectiveFormatting(for: "com.example.Unknown")
        XCTAssertEqual(unknown.polishLevel, .light)
        XCTAssertEqual(unknown.polishStyle, .work)
        XCTAssertFalse(unknown.stripTrailingPeriod)
    }
}
