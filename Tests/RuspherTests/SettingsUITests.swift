import XCTest

final class SettingsUITests: XCTestCase {
    private static let viewFiles = [
        "GeneralSettingsView.swift",
        "LLMSettingsView.swift",
        "TranslatorSettingsView.swift",
        "ModelsSettingsView.swift",
        "AboutSettingsView.swift",
        "SettingsView.swift"
    ]

    private func loadStrings(_ language: String) throws -> [String: String] {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let url = root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }

    func testNewLLMSettingsKeysExistInBothLanguages() throws {
        let en = try loadStrings("en")
        let ru = try loadStrings("ru")
        for key in ["llm.endpoint", "llm.api_key", "llm.models.loading"] {
            let enValue = try XCTUnwrap(en[key], "Missing \(key) in en")
            let ruValue = try XCTUnwrap(ru[key], "Missing \(key) in ru")
            XCTAssertFalse(enValue.isEmpty)
            XCTAssertFalse(ruValue.isEmpty)
        }
        XCTAssertNotEqual(en["llm.endpoint"], ru["llm.endpoint"])
        XCTAssertNotEqual(en["llm.api_key"], ru["llm.api_key"])
        XCTAssertNotEqual(en["llm.models.loading"], ru["llm.models.loading"])
    }

    func testSettingsViewsReferenceOnlyLocalizedKeys() throws {
        let en = try loadStrings("en")
        let ru = try loadStrings("ru")
        let regex = try NSRegularExpression(pattern: #"L10n\.tr\("([^"]+)""#)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Sources/Ruspher")

        for file in Self.viewFiles {
            let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            let keys = regex.matches(in: source, range: range).compactMap {
                Range($0.range(at: 1), in: source).map { String(source[$0]) }
            }
            for key in keys {
                XCTAssertNotNil(en[key], "\(file) references missing en key \(key)")
                XCTAssertNotNil(ru[key], "\(file) references missing ru key \(key)")
            }
        }
    }
}
