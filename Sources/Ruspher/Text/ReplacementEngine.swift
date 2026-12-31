import Foundation
import AppKit

struct Replacement: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var from: String
    var to: String

    private enum CodingKeys: String, CodingKey {
        case id
        case from
        case to
    }

    /// Starter dictionary used on first launch.
    static let defaults: [Replacement] = [
        Replacement(from: "гитхаб", to: "GitHub"),
        Replacement(from: "кубернетес", to: "Kubernetes")
    ]

    init(id: UUID = UUID(), from: String, to: String) {
        self.id = id
        self.from = from
        self.to = to
    }

    /// Lenient decoding for imported dictionaries that omit `id` and for
    /// partially populated rules.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
        to = (try? c.decodeIfPresent(String.self, forKey: .to)) ?? ""
    }
}

/// Pure text post-processing: dictionary replacements, snippet placeholders and
/// voice commands. Stateless and independent from `AppState` / `UserDefaults`.
enum ReplacementEngine {
    struct CompiledRule {
        let from: String
        let regex: NSRegularExpression?
        let expandedTo: String
        let template: String
        let hasDynamicPlaceholders: Bool
    }

    static let snippetTokens = ["{date}", "{iso_date}", "{time}", "{datetime}", "{clipboard}"]

    private static let compiledVoiceCommands: [(regex: NSRegularExpression, replacement: String)] = {
        let definitions: [(pattern: String, replacement: String)] = [
            ("[ \\t]*[,;:]?[ \\t]*(?<![\\p{L}\\p{N}_])(?:новый\\s+абзац|new\\s+paragraph)(?![\\p{L}\\p{N}_])[.,!?;:]*[ \\t]*", "\n\n"),
            ("[ \\t]*[,;:]?[ \\t]*(?<![\\p{L}\\p{N}_])(?:новая\\s+строка|new\\s+line)(?![\\p{L}\\p{N}_])[.,!?;:]*[ \\t]*", "\n")
        ]
        return definitions.compactMap { def in
            guard let regex = try? NSRegularExpression(pattern: def.pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return (regex, def.replacement)
        }
    }()

    static func compile(_ rules: [Replacement]) -> [CompiledRule] {
        rules.compactMap { rule in
            guard !rule.from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let expandedTo = rule.to
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\t", with: "\t")
            let escaped = NSRegularExpression.escapedPattern(for: rule.from)
            let prefix = rule.from.first.map(isWordChar) == true ? "(?<![\\p{L}\\p{N}_])" : ""
            let suffix = rule.from.last.map(isWordChar) == true ? "(?![\\p{L}\\p{N}_])" : ""
            let regex = try? NSRegularExpression(pattern: prefix + escaped + suffix, options: [.caseInsensitive])
            let template = NSRegularExpression.escapedTemplate(for: expandedTo)
            return CompiledRule(
                from: rule.from,
                regex: regex,
                expandedTo: expandedTo,
                template: template,
                hasDynamicPlaceholders: containsSnippetToken(expandedTo)
            )
        }
    }

    static func apply(
        rules: [Replacement],
        to text: String,
        voiceCommands: Bool = true,
        now: Date = Date(),
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        applyCompiled(
            compile(rules),
            to: text,
            voiceCommands: voiceCommands,
            now: now,
            clipboardProvider: clipboardProvider
        )
    }

    static func applyCompiled(
        _ rules: [CompiledRule],
        to text: String,
        voiceCommands: Bool,
        now: Date = Date(),
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        var result = text
        var cachedClipboard: String?? = nil
        let resolveClipboard: () -> String? = {
            if let cached = cachedClipboard {
                return cached
            }
            let value = clipboardProvider()
            cachedClipboard = .some(value)
            return value
        }

        for rule in rules {
            guard let regex = rule.regex else {
                if rule.hasDynamicPlaceholders, result.range(of: rule.from, options: .caseInsensitive) != nil {
                    let dynamic = expandSnippetPlaceholders(rule.expandedTo, now: now, clipboardProvider: resolveClipboard)
                    result = result.replacingOccurrences(of: rule.from, with: dynamic, options: .caseInsensitive)
                } else {
                    result = result.replacingOccurrences(of: rule.from, with: rule.expandedTo, options: .caseInsensitive)
                }
                continue
            }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            if rule.hasDynamicPlaceholders {
                guard regex.firstMatch(in: result, range: range) != nil else { continue }
                let dynamic = expandSnippetPlaceholders(rule.expandedTo, now: now, clipboardProvider: resolveClipboard)
                let template = NSRegularExpression.escapedTemplate(for: dynamic)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
            } else {
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: rule.template)
            }
        }

        if voiceCommands {
            result = applyVoiceCommands(to: result)
        }
        return result
    }

    static func expandSnippetPlaceholders(
        _ text: String,
        now: Date = Date(),
        locale: Locale = L10n.locale,
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        var result = text
        if result.contains("{date}") {
            let fmt = DateFormatter()
            fmt.locale = locale
            fmt.dateStyle = .short
            fmt.timeStyle = .none
            result = result.replacingOccurrences(of: "{date}", with: fmt.string(from: now))
        }
        if result.contains("{iso_date}") {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd"
            result = result.replacingOccurrences(of: "{iso_date}", with: fmt.string(from: now))
        }
        if result.contains("{time}") {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "HH:mm"
            result = result.replacingOccurrences(of: "{time}", with: fmt.string(from: now))
        }
        if result.contains("{datetime}") {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd HH:mm"
            result = result.replacingOccurrences(of: "{datetime}", with: fmt.string(from: now))
        }
        if result.contains("{clipboard}") {
            let clip = clipboardProvider() ?? ""
            result = result.replacingOccurrences(of: "{clipboard}", with: clip)
        }
        return result
    }

    private static func containsSnippetToken(_ text: String) -> Bool {
        snippetTokens.contains { text.contains($0) }
    }

    private static func applyVoiceCommands(to text: String) -> String {
        var result = text
        for command in compiledVoiceCommands {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = command.regex.stringByReplacingMatches(in: result, range: range, withTemplate: command.replacement)
        }
        return result
    }

    private static func isWordChar(_ character: Character) -> Bool {
        character == "_" || character.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
    }
}

/// Pre-compiled replacement processor for the hot dictation path.
struct TextProcessor {
    let rules: [Replacement]
    let voiceCommands: Bool
    private let compiled: [ReplacementEngine.CompiledRule]

    init(rules: [Replacement], voiceCommands: Bool) {
        self.rules = rules
        self.voiceCommands = voiceCommands
        self.compiled = ReplacementEngine.compile(rules)
    }

    func apply(
        to text: String,
        now: Date = Date(),
        clipboardProvider: () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) -> String {
        ReplacementEngine.applyCompiled(
            compiled,
            to: text,
            voiceCommands: voiceCommands,
            now: now,
            clipboardProvider: clipboardProvider
        )
    }

    var protectedCapitalizedTerms: [String] {
        rules
            .map { $0.to.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && ($0.first?.isUppercase == true) }
    }
}
