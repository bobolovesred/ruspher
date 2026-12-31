import AppKit
import ApplicationServices

/// Inserts text into the focused text field. First tries the Accessibility API
/// (no clipboard involved), then falls back to clipboard + synthetic Cmd+V.
///
/// Some apps (notably Qt/Telegram) report success for `AXSelectedText` but
/// ignore the change. The AX paths therefore verify the field value and only
/// report success when the value actually changed.
enum TextInserter {
    private static let strategyCache = InsertionStrategyCache(defaults: .standard)

    /// Result of an insertion attempt. The legacy Bool APIs remain available as
    /// wrappers, but callers that need to preserve the prepared fallback text
    /// (smart-case/auto-space) or avoid overwriting text that TextInserter
    /// already copied to the clipboard under Secure Input should use the
    /// `...Result` variants.
    struct InsertResult {
        let inserted: Bool
        /// Text after smart-case/auto-space preparation; copy this on manual fallback.
        let preparedText: String
        /// True when the prepared text was already placed in the clipboard.
        let copiedToClipboard: Bool
        /// True when the insertion was performed via the clipboard paste path.
        let usedClipboard: Bool
    }

    static func cachedStrategy(for key: String?) -> InsertStrategy? {
        strategyCache.strategy(for: key)
    }

    static func saveStrategy(_ strategy: InsertStrategy, for key: String?) {
        strategyCache.save(strategy, for: key)
    }

    static let insertionStateLock = NSLock()
    static var lastInsertAt: Date?
    static var lastInsertPID: pid_t?
    static var lastInsertChar: Character?

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "co.zeit.hyper",
        "org.alacritty",
        "com.github.wez.wezterm"
    ]

    /// Terminal emulators should not get auto-spaces or smart-lowercasing, which
    /// can corrupt CLI flags, file paths, and multiline AI terminal prompts.
    static func isTerminalApp(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return terminalBundleIDs.contains(bundleID)
    }

    private static let insertQueue = DispatchQueue(label: "dev.ruspher.inserter", qos: .userInteractive)

    struct FrontAppSnapshot {
        let pid: pid_t?
        let name: String
        let bundleID: String?

        static func captureCurrent() -> FrontAppSnapshot {
            let app = NSWorkspace.shared.frontmostApplication
            return FrontAppSnapshot(
                pid: app?.processIdentifier,
                name: app?.localizedName ?? "?",
                bundleID: app?.bundleIdentifier
            )
        }
    }

    @discardableResult
    static func insert(
        _ text: String,
        autoSpace: Bool = true,
        smartCase: Bool = true,
        protectedTerms: [String] = []
    ) -> Bool {
        insertWithResult(
            text,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        ).inserted
    }

    @discardableResult
    static func insertWithResult(
        _ text: String,
        autoSpace: Bool = true,
        smartCase: Bool = true,
        protectedTerms: [String] = []
    ) -> InsertResult {
        guard !text.isEmpty else {
            return InsertResult(inserted: true, preparedText: "", copiedToClipboard: false, usedClipboard: false)
        }
        guard isAccessibilityTrusted() else {
            Log.write("insert: accessibility not granted")
            return InsertResult(inserted: false, preparedText: text, copiedToClipboard: false, usedClipboard: false)
        }

        let frontApp = FrontAppSnapshot.captureCurrent()
        let isTerminal = isTerminalApp(bundleID: frontApp.bundleID)
        let effectiveAutoSpace = isTerminal ? false : autoSpace
        let effectiveSmartCase = isTerminal ? false : smartCase
        let axOutcome = insertViaAccessibility(
            text,
            frontApp: frontApp,
            autoSpace: effectiveAutoSpace,
            smartCase: effectiveSmartCase,
            protectedTerms: protectedTerms
        )
        return finalizeInsertSyncResult(
            axOutcome: axOutcome,
            frontPID: frontApp.pid,
            autoSpace: effectiveAutoSpace,
            smartCase: effectiveSmartCase,
            protectedTerms: protectedTerms
        )
    }

    /// Runs Accessibility lookup, write, and async-verification polling off the
    /// main thread so slow/Electron apps never stall the overlay animation.
    /// Clipboard fallback and completion always run on the main thread.
    static func insertAsync(
        _ text: String,
        autoSpace: Bool = true,
        smartCase: Bool = true,
        protectedTerms: [String] = [],
        completion: @escaping (Bool) -> Void
    ) {
        insertAsyncWithResult(
            text,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        ) { result in
            completion(result.inserted)
        }
    }

    /// Same as `insertAsync`, but reports the prepared fallback text and whether
    /// it was already copied to the clipboard (Secure Input), so callers do not
    /// overwrite the prepared text with the raw transcript.
    static func insertAsyncWithResult(
        _ text: String,
        autoSpace: Bool = true,
        smartCase: Bool = true,
        protectedTerms: [String] = [],
        completion: @escaping (InsertResult) -> Void
    ) {
        let runOnMain = {
            guard !text.isEmpty else {
                completion(InsertResult(inserted: true, preparedText: "", copiedToClipboard: false, usedClipboard: false))
                return
            }
            guard isAccessibilityTrusted() else {
                Log.write("insert: accessibility not granted")
                completion(InsertResult(inserted: false, preparedText: text, copiedToClipboard: false, usedClipboard: false))
                return
            }

            let frontApp = FrontAppSnapshot.captureCurrent()
            let isTerminal = isTerminalApp(bundleID: frontApp.bundleID)
            let effectiveAutoSpace = isTerminal ? false : autoSpace
            let effectiveSmartCase = isTerminal ? false : smartCase
            // Accessibility calls into our own process are dispatched directly on the
            // caller thread by AppKit and mutate NSTextView synchronously. Doing that
            // from insertQueue (a background queue) trips AppKit's main-queue assertions
            // and crashes with SIGTRAP. Keep self-targeted insertion on the main thread.
            if frontApp.pid == ProcessInfo.processInfo.processIdentifier {
                let axOutcome = insertViaAccessibility(
                    text,
                    frontApp: frontApp,
                    autoSpace: effectiveAutoSpace,
                    smartCase: effectiveSmartCase,
                    protectedTerms: protectedTerms
                )
                finalizeInsertAsyncResult(
                    axOutcome: axOutcome,
                    frontPID: frontApp.pid,
                    autoSpace: effectiveAutoSpace,
                    smartCase: effectiveSmartCase,
                    protectedTerms: protectedTerms,
                    completion: completion
                )
                return
            }
            insertQueue.async {
                let axOutcome = insertViaAccessibility(
                    text,
                    frontApp: frontApp,
                    autoSpace: effectiveAutoSpace,
                    smartCase: effectiveSmartCase,
                    protectedTerms: protectedTerms
                )
                DispatchQueue.main.async {
                    finalizeInsertAsyncResult(
                        axOutcome: axOutcome,
                        frontPID: frontApp.pid,
                        autoSpace: effectiveAutoSpace,
                        smartCase: effectiveSmartCase,
                        protectedTerms: protectedTerms,
                        completion: completion
                    )
                }
            }
        }

        if Thread.isMainThread {
            runOnMain()
        } else {
            DispatchQueue.main.async(execute: runOnMain)
        }
    }

    static func applySmartCase(
        _ text: String,
        precedingNonSpace: Character?,
        protectedTerms: [String] = []
    ) -> String {
        guard let precedingNonSpace else { return text }
        let sentenceEnders: Set<Character> = [".", "!", "?", "…", ":", "\n", "\r"]
        if sentenceEnders.contains(precedingNonSpace) {
            return text
        }

        // Skip leading quotes/emoji/punctuation so `"Hello` and `😀Hello` are
        // still smart-cased, instead of bailing out because `text.first` is not
        // an uppercase letter.
        guard let letterIndex = text.firstIndex(where: { $0.isLetter }) else { return text }
        if letterIndex > text.startIndex {
            let prefix = text[..<letterIndex]
            // Preserve digit-prefixed tokens like "3D"; only leading
            // punctuation/quotes/emoji are transparent prefixes.
            if prefix.contains(where: { $0.isNumber }) { return text }
        }
        let firstLetter = text[letterIndex]
        guard firstLetter.isUppercase else { return text }

        let wordSlice = text[letterIndex...]
        let firstWord = String(wordSlice.prefix { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" })
        if firstWord.count > 1, firstWord.dropFirst().contains(where: \.isUppercase) {
            return text
        }
        let englishI: Set<String> = ["I", "I'm", "I've", "I'll", "I'd", "I’m", "I’ve", "I’ll", "I’d"]
        if englishI.contains(firstWord) {
            return text
        }
        let remainder = String(wordSlice)
        for term in protectedTerms where !term.isEmpty {
            if matchesProtectedTermPrefix(remainder, term: term) {
                return text
            }
        }

        let afterIndex = text.index(after: letterIndex)
        return String(text[..<letterIndex]) + String(firstLetter).lowercased() + String(text[afterIndex...])
    }

    /// Ensures a protected term like `"Go"` protects `"Go"` and `"Go,"`
    /// without blocking lowercasing of unrelated words like `"Good"`.
    private static func matchesProtectedTermPrefix(_ text: String, term: String) -> Bool {
        guard text.hasPrefix(term) else { return false }
        let endIndex = text.index(text.startIndex, offsetBy: term.count)
        guard endIndex < text.endIndex else { return true }
        let next = text[endIndex]
        return !(next.isLetter || next.isNumber || next == "_")
    }

    private static let openingDelimiters: Set<Character> = ["(", "[", "{", "«", "“", "‘", "/", "-", "–", "—"]
    private static let attachingPunctuation: Set<Character> = [
        ",", ".", "!", "?", ":", ";", ")", "]", "}", "»", "”", "’", "…", "-", "–", "—"
    ]

    private static func isOpeningDelimiterBeforeInsertion(_ char: Character, precededBy previous: Character?) -> Bool {
        if openingDelimiters.contains(char) { return true }
        guard char == "\"" || char == "'" else { return false }
        // Straight quotes are ambiguous on their own. Treat them as opening at
        // the start of the field or after whitespace/an opening delimiter, and
        // as closing when they follow word content (`He said "Hi"| world`).
        guard let previous else { return true }
        if previous.isWhitespace || previous.isNewline || openingDelimiters.contains(previous) {
            return true
        }
        return previous == "\"" || previous == "'"
    }

    private static func isOpeningDelimiterAfterInsertion(_ char: Character, in text: String) -> Bool {
        if openingDelimiters.contains(char) { return true }
        guard char == "\"" || char == "'" else { return false }
        // A trailing straight quote is opening if it has nothing or only a
        // delimiter/whitespace before it (`He said "`), closing otherwise (`"Hi"`).
        guard let previous = text.dropLast().last else { return true }
        if previous.isWhitespace || previous.isNewline || openingDelimiters.contains(previous) {
            return true
        }
        return previous == "\"" || previous == "'"
    }

    static func applyAutoSpace(
        _ text: String,
        preceding: Character?,
        following: Character?,
        precedingBefore: Character? = nil
    ) -> String {
        guard let first = text.first, let last = text.last else { return text }

        var result = text
        if let preceding,
           !preceding.isWhitespace,
           !preceding.isNewline,
           !isOpeningDelimiterBeforeInsertion(preceding, precededBy: precedingBefore),
           !first.isWhitespace,
           !first.isNewline,
           !attachingPunctuation.contains(first) {
            result = " " + result
        }

        if let following,
           (following.isLetter || following.isNumber),
           !last.isWhitespace,
           !last.isNewline,
           !isOpeningDelimiterAfterInsertion(last, in: text) {
            result += " "
        }

        return result
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
