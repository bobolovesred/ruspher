import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case system
    case ru
    case en

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L10n.tr("lang.system")
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
}

/// Lightweight localization helper backed by standard `en.lproj` / `ru.lproj`
/// `Localizable.strings` files so the app works both with macOS per-app language
/// settings and live in-app switching.
enum L10n {
    enum ResolvedLanguage: String {
        case ru
        case en
    }

    private static var _overrideLanguage: AppLanguage = .system

    /// Explicitly sets the language used by `L10n` (called from `AppState` and
    /// CLI entry points) instead of reading legacy `UserDefaults` keys.
    static func configure(language: AppLanguage) {
        overrideLanguage = language
    }

    /// Loads the persisted settings from the given defaults and applies their
    /// `appLanguage`. Safe to call from headless CLI modes.
    static func configure(from defaults: UserDefaults) {
        let settings = SettingsStore(defaults: defaults).load()
        configure(language: settings.appLanguage)
    }

    static var overrideLanguage: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _overrideLanguage
        }
        set {
            lock.lock()
            _overrideLanguage = newValue
            lock.unlock()
        }
    }

    static var resolvedLanguage: ResolvedLanguage {
        switch overrideLanguage {
        case .ru:
            return .ru
        case .en:
            return .en
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("ru") ? .ru : .en
        }
    }

    static var locale: Locale {
        Locale(identifier: resolvedLanguage == .ru ? "ru_RU" : "en_US")
    }

    private static let lock = NSLock()
    private static var bundleCache: [ResolvedLanguage: Bundle] = [:]

    private static func bundle(for lang: ResolvedLanguage) -> Bundle? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = bundleCache[lang] {
            return cached
        }
        if let path = Bundle.main.path(forResource: lang.rawValue, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            bundleCache[lang] = bundle
            return bundle
        }
        return nil
    }

    static func tr(_ key: String) -> String {
        let lang = resolvedLanguage
        if let bundle = bundle(for: lang) {
            let value = bundle.localizedString(forKey: key, value: nil, table: nil)
            if value != key {
                return value
            }
        }
        // Fallback for non-bundled dev/test runs (`swift test` / `.build/debug/Ruspher`).
        if let fallback = devStrings(for: lang)?[key] {
            return fallback
        }
        return key
    }

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = tr(key)
        return String(format: format, locale: locale, arguments: args)
    }

    private static var devCache: [ResolvedLanguage: [String: String]] = [:]

    private static func devStrings(for lang: ResolvedLanguage) -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = devCache[lang] {
            return cached
        }
        let relative = "Resources/\(lang.rawValue).lproj/Localizable.strings"
        let repoURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relative)
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(relative)

        for url in [repoURL, cwdURL] {
            if let dict = NSDictionary(contentsOf: url) as? [String: String] {
                devCache[lang] = dict
                return dict
            }
        }
        return nil
    }

    // MARK: - Formatting helpers

    static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 {
            return tr("fmt.seconds", total)
        }
        let minutes = total / 60
        let secs = total % 60
        if minutes < 60 {
            return secs > 0 ? tr("fmt.minutes_seconds", minutes, secs) : tr("fmt.minutes", minutes)
        }
        let hours = minutes / 60
        let remMin = minutes % 60
        return remMin > 0 ? tr("fmt.hours_minutes", hours, remMin) : tr("fmt.hours", hours)
    }

    static func pluralDays(_ count: Int, language: ResolvedLanguage = L10n.resolvedLanguage) -> String {
        switch language {
        case .en:
            return "\(count) \(count == 1 ? "day" : "days")"
        case .ru:
            let mod100 = count % 100
            let mod10 = count % 10
            let word: String
            if mod100 >= 11 && mod100 <= 14 {
                word = "дней"
            } else if mod10 == 1 {
                word = "день"
            } else if mod10 >= 2 && mod10 <= 4 {
                word = "дня"
            } else {
                word = "дней"
            }
            return "\(count) \(word)"
        }
    }

    static func pluralDictations(_ count: Int, language: ResolvedLanguage = L10n.resolvedLanguage) -> String {
        switch language {
        case .en:
            return "\(count) \(count == 1 ? "dictation" : "dictations")"
        case .ru:
            let mod100 = count % 100
            let mod10 = count % 10
            let word: String
            if mod100 >= 11 && mod100 <= 14 {
                word = "диктовок"
            } else if mod10 == 1 {
                word = "диктовка"
            } else if mod10 >= 2 && mod10 <= 4 {
                word = "диктовки"
            } else {
                word = "диктовок"
            }
            return "\(count) \(word)"
        }
    }
}
