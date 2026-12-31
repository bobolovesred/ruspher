import Foundation
import XCTest
@testable import Ruspher

final class AppRouterTests: XCTestCase {
    func testURLRouterParsesAllKnownCommands() throws {
        let cases: [(String, AppCommand)] = [
            ("ruspher://dictate", .dictate),
            ("ruspher://toggle", .dictate),
            ("ruspher://translate", .translate),
            ("ruspher://command", .command),
            ("ruspher://edit", .command),
            ("ruspher://paste", .pasteLast),
            ("ruspher://paste-last", .pasteLast),
            ("ruspher://history", .quickHistory),
            ("ruspher://quick-history", .quickHistory),
            ("ruspher://scratchpad", .scratchpad),
            ("ruspher://note", .scratchpad),
            ("ruspher://settings", .settings),
            ("ruspher://stats", .stats),
            ("ruspher://models", .models),
            ("ruspher://transcribe-file", .transcribeFile),
            ("ruspher://file", .transcribeFile)
        ]

        for (raw, expected) in cases {
            let url = try XCTUnwrap(URL(string: raw))
            let parsed = try XCTUnwrap(AppURLRouter.parse(url))
            XCTAssertEqual(parsed.command, expected, raw)
        }
    }

    func testURLRouterParsesPathFallbackAndCaseInsensitiveScheme() throws {
        let url = try XCTUnwrap(URL(string: "RUSPHER:///Dictate"))
        let parsed = try XCTUnwrap(AppURLRouter.parse(url))
        XCTAssertEqual(parsed.action, "dictate")
        XCTAssertEqual(parsed.command, .dictate)
    }

    func testURLRouterRejectsForeignSchemeAndUnknownAction() throws {
        let foreign = try XCTUnwrap(URL(string: "https://example.com/dictate"))
        XCTAssertNil(AppURLRouter.parse(foreign))

        let unknown = try XCTUnwrap(URL(string: "ruspher://unknown-action"))
        let parsed = try XCTUnwrap(AppURLRouter.parse(unknown))
        XCTAssertEqual(parsed.action, "unknown-action")
        XCTAssertNil(parsed.command)
    }

    func testOnboardingPreferencesRoundTrip() {
        let (defaults, _) = makeTestDefaults(self)
        let preferences = UserDefaultsOnboardingPreferences(defaults: defaults)

        XCTAssertFalse(preferences.didCompleteOnboarding)
        XCTAssertFalse(preferences.didShowFirstRunHint)

        preferences.didCompleteOnboarding = true
        preferences.didShowFirstRunHint = true

        let reloaded = UserDefaultsOnboardingPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.didCompleteOnboarding)
        XCTAssertTrue(reloaded.didShowFirstRunHint)
        XCTAssertTrue(defaults.bool(forKey: "didCompleteOnboarding"))
        XCTAssertTrue(defaults.bool(forKey: "didShowFirstRunHint"))
    }
}
