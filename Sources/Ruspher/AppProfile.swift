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
    static func applyTrailingPeriodRule(_ text: String, strip: Bool) -> String {
        guard strip else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("."), !trimmed.hasSuffix("..") else { return text }
        guard !trimmed.contains("\n") else { return text }

        // Keep trailing period on multi-sentence text (another sentence ender inside).
        let body = trimmed.dropLast()
        let innerSentenceEnders: Set<Character> = [".", "!", "?", "…"]
        if body.contains(where: { innerSentenceEnders.contains($0) }) {
            return text
        }
        return String(body)
    }
}
