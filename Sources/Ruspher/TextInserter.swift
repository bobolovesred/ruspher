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
        guard !text.isEmpty else { return true }
        guard isAccessibilityTrusted() else {
            Log.write("insert: accessibility not granted")
            return false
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
        return finalizeInsertSync(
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
        let runOnMain = {
            guard !text.isEmpty else {
                completion(true)
                return
            }
            guard isAccessibilityTrusted() else {
                Log.write("insert: accessibility not granted")
                completion(false)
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
                finalizeInsertAsync(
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
                    finalizeInsertAsync(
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
        guard let precedingNonSpace, let first = text.first, first.isUppercase else {
            return text
        }
        let sentenceEnders: Set<Character> = [".", "!", "?", "…", ":", "\n", "\r"]
        if sentenceEnders.contains(precedingNonSpace) {
            return text
        }

        let firstWord = String(text.prefix { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" })
        if firstWord.count > 1, firstWord.dropFirst().contains(where: \.isUppercase) {
            return text
        }
        let englishI: Set<String> = ["I", "I'm", "I've", "I'll", "I'd", "I’m", "I’ve", "I’ll", "I’d"]
        if englishI.contains(firstWord) {
            return text
        }
        for term in protectedTerms where !term.isEmpty {
            if matchesProtectedTermPrefix(text, term: term) {
                return text
            }
        }

        return first.lowercased() + text.dropFirst()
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

    static func applyAutoSpace(_ text: String, preceding: Character?, following: Character?) -> String {
        guard let first = text.first, let last = text.last else { return text }

        let openingDelimiters: Set<Character> = ["(", "[", "{", "«", "\"", "'", "“", "‘", "/", "-", "–", "—"]
        let attachingPunctuation: Set<Character> = [",", ".", "!", "?", ":", ";", ")", "]", "}", "»", "…", "-", "–", "—"]

        var result = text
        if let preceding,
           !preceding.isWhitespace,
           !preceding.isNewline,
           !openingDelimiters.contains(preceding),
           !first.isWhitespace,
           !first.isNewline,
           !attachingPunctuation.contains(first) {
            result = " " + result
        }

        if let following,
           (following.isLetter || following.isNumber),
           !last.isWhitespace,
           !last.isNewline,
           !openingDelimiters.contains(last) {
            result += " "
        }

        return result
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
