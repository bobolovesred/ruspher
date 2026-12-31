import Foundation

enum PolishLevel: String, CaseIterable, Identifiable, Codable {
    case off
    case light
    case clean

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return L10n.tr("polish.level.off")
        case .light: return L10n.tr("polish.level.light")
        case .clean: return L10n.tr("polish.level.clean")
        }
    }
}

enum PolishStyle: String, CaseIterable, Identifiable, Codable {
    case auto
    case casual
    case work
    case email

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L10n.tr("polish.style.auto")
        case .casual: return L10n.tr("polish.style.casual")
        case .work: return L10n.tr("polish.style.work")
        case .email: return L10n.tr("polish.style.email")
        }
    }

    var promptHint: String {
        switch self {
        case .auto:
            return "Match the natural tone implied by the text and target app."
        case .casual:
            return "Keep a casual, friendly messaging tone suitable for chats like Telegram or Slack."
        case .work:
            return "Use a crisp, professional tone suitable for work messages and docs."
        case .email:
            return "Format cleanly with natural paragraphs suitable for a polite professional email."
        }
    }
}

/// Per-application formatting and post-processing profile keyed by `bundleIdentifier`.
struct AppProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var bundleID: String
    var appName: String
    var polishLevel: PolishLevel = .off
    var polishStyle: PolishStyle = .auto
    var autoSpace: Bool = true
    var smartCase: Bool = true
    var stripTrailingPeriod: Bool = false

    init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String,
        polishLevel: PolishLevel = .off,
        polishStyle: PolishStyle = .auto,
        autoSpace: Bool = true,
        smartCase: Bool = true,
        stripTrailingPeriod: Bool = false
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.polishLevel = polishLevel
        self.polishStyle = polishStyle
        self.autoSpace = autoSpace
        self.smartCase = smartCase
        self.stripTrailingPeriod = stripTrailingPeriod
    }

    enum CodingKeys: String, CodingKey {
        case id
        case bundleID
        case appName
        case polishLevel
        case polishStyle
        case autoSpace
        case smartCase
        case stripTrailingPeriod
    }

    /// Tolerant decoding: missing fields or unknown enum values in one profile
    /// fall back to defaults instead of failing the whole `[AppProfile]` array.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppProfile(bundleID: "", appName: "")
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? d.id
        bundleID = (try? c.decodeIfPresent(String.self, forKey: .bundleID)) ?? d.bundleID
        appName = (try? c.decodeIfPresent(String.self, forKey: .appName)) ?? d.appName
        polishLevel = (try? c.decodeIfPresent(PolishLevel.self, forKey: .polishLevel)) ?? d.polishLevel
        polishStyle = (try? c.decodeIfPresent(PolishStyle.self, forKey: .polishStyle)) ?? d.polishStyle
        autoSpace = (try? c.decodeIfPresent(Bool.self, forKey: .autoSpace)) ?? d.autoSpace
        smartCase = (try? c.decodeIfPresent(Bool.self, forKey: .smartCase)) ?? d.smartCase
        stripTrailingPeriod = (try? c.decodeIfPresent(Bool.self, forKey: .stripTrailingPeriod)) ?? d.stripTrailingPeriod
    }

    static func matching(bundleID: String?, in profiles: [AppProfile]) -> AppProfile? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return profiles.first { $0.bundleID == bundleID }
    }

    static func starterProfiles() -> [AppProfile] {
        [
            AppProfile(
                bundleID: "ru.keepcoder.Telegram",
                appName: "Telegram",
                polishLevel: .off,
                polishStyle: .casual,
                autoSpace: true,
                smartCase: true,
                stripTrailingPeriod: true
            ),
            AppProfile(
                bundleID: "com.tinyspeck.slackmacgap",
                appName: "Slack",
                polishLevel: .light,
                polishStyle: .casual,
                autoSpace: true,
                smartCase: true,
                stripTrailingPeriod: true
            ),
            AppProfile(
                bundleID: "com.apple.mail",
                appName: "Mail",
                polishLevel: .clean,
                polishStyle: .email,
                autoSpace: true,
                smartCase: true,
                stripTrailingPeriod: false
            ),
            AppProfile(
                bundleID: "com.todesktop.230313mzl4w4u92",
                appName: "Cursor",
                polishLevel: .off,
                polishStyle: .work,
                autoSpace: false,
                smartCase: false,
                stripTrailingPeriod: false
            )
        ]
    }

    /// Removes a single trailing period on short single-sentence chat phrases
    /// without touching ellipses (`...`), abbreviations, URLs, or multi-sentence text.
    /// Preserves leading/trailing whitespace and returns the original text when
    /// nothing meaningful would remain.
    static func applyTrailingPeriodRule(_ text: String, strip: Bool) -> String {
        guard strip else { return text }
        guard !text.contains("\n"), !text.contains("\r") else { return text }

        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("."), !trimmed.hasSuffix("..") else { return text }

        // Keep trailing period on multi-sentence text (another sentence ender inside).
        let body = String(trimmed.dropLast())
        guard !body.isEmpty else { return text }
        let innerSentenceEnders: Set<Character> = [".", "!", "?", "…"]
        if body.contains(where: { innerSentenceEnders.contains($0) }) {
            return text
        }

        guard let dotIndex = text.lastIndex(where: { !$0.isWhitespace }) else { return text }
        return String(text[..<dotIndex]) + text[text.index(after: dotIndex)...]
    }
}
