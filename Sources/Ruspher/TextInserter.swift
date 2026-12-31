import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Inserts text into the focused text field. First tries the Accessibility API
/// (no clipboard involved), then falls back to clipboard + synthetic Cmd+V.
///
/// Some apps (notably Qt/Telegram) report success for `AXSelectedText` but
/// ignore the change. The AX paths therefore verify the field value and only
/// report success when the value actually changed.
enum TextInserter {
    private enum InsertStrategy: String, Codable {
        case selectedText
        case value
        case clipboard
    }

    private struct CachedStrategy: Codable {
        var strategy: InsertStrategy
        var updatedAt: Date
    }

    private static let strategyDefaultsKey = "insertStrategyCache"
    private static let clipboardHintTTL: TimeInterval = 24 * 60 * 60
    private static let axStrategyTTL: TimeInterval = 30 * 24 * 60 * 60
    private static let maxCachedStrategies = 200
    private static let cacheLock = NSLock()
    private static var strategyCache: [String: CachedStrategy] = {
        guard let data = UserDefaults.standard.data(forKey: strategyDefaultsKey),
              let decoded = try? JSONDecoder().decode([String: CachedStrategy].self, from: data) else {
            return [:]
        }
        return decoded
    }()

    private static var lastInsertAt: Date?
    private static var lastInsertPID: pid_t?
    private static var lastInsertChar: Character?

    private static func cachedStrategy(for key: String?) -> InsertStrategy? {
        guard let key else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let entry = strategyCache[key] else { return nil }
        let ttl = entry.strategy == .clipboard ? clipboardHintTTL : axStrategyTTL
        if Date().timeIntervalSince(entry.updatedAt) > ttl {
            strategyCache.removeValue(forKey: key)
            persistStrategyCacheLocked()
            return nil
        }
        return entry.strategy
    }

    private static func saveStrategy(_ strategy: InsertStrategy, for key: String?) {
        guard let key else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let existing = strategyCache[key]
        if existing?.strategy == strategy,
           let updatedAt = existing?.updatedAt,
           Date().timeIntervalSince(updatedAt) < 3600 {
            return
        }
        strategyCache[key] = CachedStrategy(strategy: strategy, updatedAt: Date())
        if strategyCache.count > maxCachedStrategies {
            let sorted = strategyCache.sorted { $0.value.updatedAt > $1.value.updatedAt }
            strategyCache = Dictionary(uniqueKeysWithValues: sorted.prefix(maxCachedStrategies).map { ($0.key, $0.value) })
        }
        persistStrategyCacheLocked()
    }

    private static func persistStrategyCacheLocked() {
        if let data = try? JSONEncoder().encode(strategyCache) {
            UserDefaults.standard.set(data, forKey: strategyDefaultsKey)
        }
    }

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

    /// Reads the currently selected text from the focused app via Accessibility
    /// without touching the clipboard. Returns `nil` when nothing is selected or AX is unavailable.
    static func readSelectedText() -> String? {
        guard isAccessibilityTrusted() else { return nil }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let element = focusedElement(pid: frontPID) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.4)
        guard let selected = stringAttribute(element, kAXSelectedTextAttribute as CFString) else {
            return nil
        }
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selected
    }

    private static let insertQueue = DispatchQueue(label: "dev.ruspher.inserter", qos: .userInteractive)

    private struct FrontAppSnapshot {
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

    private static func prepareClipboardText(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> String {
        var clipboardText = axOutcome.text
        cacheLock.lock()
        let prevPID = lastInsertPID
        let prevAt = lastInsertAt
        let prevChar = lastInsertChar
        cacheLock.unlock()

        if autoSpace, !axOutcome.inspectedContext,
           let frontPID,
           let lastPID = prevPID, lastPID == frontPID,
           let lastAt = prevAt, Date().timeIntervalSince(lastAt) < 12 {
            if smartCase {
                clipboardText = applySmartCase(
                    clipboardText,
                    precedingNonSpace: prevChar,
                    protectedTerms: protectedTerms
                )
            }
            clipboardText = applyAutoSpace(clipboardText, preceding: prevChar, following: nil)
        }
        return clipboardText
    }

    private static func finalizeInsertSync(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> Bool {
        if axOutcome.inserted {
            recordInsertion(axOutcome.text, pid: frontPID)
            return true
        }

        let clipboardText = prepareClipboardText(
            axOutcome: axOutcome,
            frontPID: frontPID,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        )

        Log.write("insert: falling back to clipboard")
        let pasted = pasteViaClipboard(
            clipboardText,
            verifyElement: axOutcome.element,
            valueBefore: axOutcome.valueBefore
        )
        if pasted {
            recordInsertion(clipboardText, pid: frontPID)
            if axOutcome.shouldCacheClipboard {
                saveStrategy(.clipboard, for: axOutcome.cacheKey)
            }
        }
        return pasted
    }

    private static func finalizeInsertAsync(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String],
        completion: @escaping (Bool) -> Void
    ) {
        if axOutcome.inserted {
            recordInsertion(axOutcome.text, pid: frontPID)
            completion(true)
            return
        }

        let clipboardText = prepareClipboardText(
            axOutcome: axOutcome,
            frontPID: frontPID,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        )

        Log.write("insert: falling back to clipboard")
        pasteViaClipboardAsync(
            clipboardText,
            verifyElement: axOutcome.element,
            valueBefore: axOutcome.valueBefore
        ) { pasted, usedClipboard in
            if pasted {
                recordInsertion(clipboardText, pid: frontPID)
                if usedClipboard, axOutcome.shouldCacheClipboard {
                    saveStrategy(.clipboard, for: axOutcome.cacheKey)
                }
            }
            completion(pasted)
        }
    }

    private static func recordInsertion(_ text: String, pid: pid_t?) {
        cacheLock.lock()
        lastInsertAt = Date()
        lastInsertPID = pid
        lastInsertChar = text.last
        cacheLock.unlock()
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

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Accessibility

    private static let textRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"
    ]

    private static func focusedElement(pid: pid_t?) -> AXUIElement? {
        // Some apps (Telegram/Qt among them) expose no system-wide focused
        // element but do expose an application-level one.
        let system = AXUIElementCreateSystemWide()
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute as CFString) {
            return element
        }

        guard let pid else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        return elementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
    }

    private struct AXInsertOutcome {
        let inserted: Bool
        let text: String
        let inspectedContext: Bool
        var element: AXUIElement? = nil
        var valueBefore: String? = nil
        var cacheKey: String? = nil
        var shouldCacheClipboard: Bool = false
    }

    /// Chromium/Electron/web apps accept AX writes and apply them asynchronously
    /// in the renderer process. Polling briefly avoids falsely treating a pending
    /// write as ignored and firing a second AXValue write or a third Cmd+V paste.
    private static func waitForValueChange(
        element: AXUIElement,
        from valueBefore: String,
        timeout: TimeInterval = 0.12
    ) -> (changed: Bool, valueAfter: String?, elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        var lastValue = stringAttribute(element, kAXValueAttribute as CFString)
        if let lastValue, lastValue != valueBefore {
            return (true, lastValue, 0)
        }

        let deadline = start + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            usleep(10_000)
            lastValue = stringAttribute(element, kAXValueAttribute as CFString)
            if let lastValue, lastValue != valueBefore {
                let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
                return (true, lastValue, elapsed)
            }
        }
        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
        return (false, lastValue, elapsed)
    }

    private static func surroundingCharacters(
        in value: String,
        selection: NSRange
    ) -> (preceding: Character?, precedingNonSpace: Character?, following: Character?) {
        let ns = value as NSString
        guard selection.location >= 0,
              selection.location + selection.length <= ns.length else {
            return (nil, nil, nil)
        }

        var preceding: Character?
        var precedingNonSpace: Character?
        if selection.location > 0,
           let prefixRange = Range(NSRange(location: 0, length: selection.location), in: value),
           prefixRange.upperBound > value.startIndex {
            let prevIndex = value.index(before: prefixRange.upperBound)
            preceding = value[prevIndex]

            var idx = prevIndex
            while true {
                let ch = value[idx]
                if ch.isNewline || !ch.isWhitespace {
                    precedingNonSpace = ch
                    break
                }
                if idx == value.startIndex { break }
                idx = value.index(before: idx)
            }
        }

        let endLocation = selection.location + selection.length
        var following: Character?
        if endLocation < ns.length,
           let suffixRange = Range(NSRange(location: endLocation, length: ns.length - endLocation), in: value),
           suffixRange.lowerBound < value.endIndex {
            following = value[suffixRange.lowerBound]
        }

        return (preceding, precedingNonSpace, following)
    }

    private static func insertViaAccessibility(
        _ text: String,
        frontApp: FrontAppSnapshot,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> AXInsertOutcome {
        guard let element = focusedElement(pid: frontApp.pid) else {
            Log.write("insert target: no focused element")
            return AXInsertOutcome(inserted: false, text: text, inspectedContext: false)
        }
        // Prevent a sluggish or hung target app from freezing the inserter queue.
        AXUIElementSetMessagingTimeout(element, 0.8)

        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? "?"
        let app = frontApp.name
        let cacheKey = frontApp.bundleID.map { "\($0)::\(role)" }
        let hint = cachedStrategy(for: cacheKey)
        Log.write("insert target: app=\(app) role=\(role)\(hint.map { " hint=\($0.rawValue)" } ?? "")")

        // Do not write into a focused window/group/list item. Clipboard paste is
        // both safer and more likely to work there.
        guard textRoles.contains(role) else {
            Log.write("insert: focused element is not a text field")
            return AXInsertOutcome(inserted: false, text: text, inspectedContext: false)
        }

        let valueBefore = stringAttribute(element, kAXValueAttribute as CFString)
        let selectedBefore = stringAttribute(element, kAXSelectedTextAttribute as CFString)

        var payload = text
        var inspectedContext = false
        var resolvedSelection: NSRange?
        if let current = valueBefore {
            var selection = NSRange(location: (current as NSString).length, length: 0)
            if let range = selectedRange(element) {
                selection = NSRange(location: range.location, length: range.length)
            }
            resolvedSelection = selection
            let context = surroundingCharacters(in: current, selection: selection)
            if smartCase {
                payload = applySmartCase(
                    payload,
                    precedingNonSpace: context.precedingNonSpace,
                    protectedTerms: protectedTerms
                )
            }
            if autoSpace {
                payload = applyAutoSpace(payload, preceding: context.preceding, following: context.following)
            }
            inspectedContext = true
        }

        if hint == .clipboard {
            Log.write("insert: skipping AX (cached clipboard strategy)")
            return AXInsertOutcome(
                inserted: false,
                text: payload,
                inspectedContext: inspectedContext,
                cacheKey: cacheKey,
                shouldCacheClipboard: true
            )
        }

        func trySelectedText() -> AXInsertOutcome? {
            guard isSettable(element, kAXSelectedTextAttribute as CFString) else {
                Log.write("insert: ax selectedText not settable")
                return nil
            }
            guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, payload as CFString) == .success else {
                Log.write("insert: ax selectedText failed")
                return nil
            }
            guard let valueBefore else {
                Log.write("insert: ax selectedText unverifiable (no AXValue)")
                return nil
            }
            if selectedBefore == payload {
                Log.write("insert: ax selectedText (replaced identical selection)")
                saveStrategy(.selectedText, for: cacheKey)
                return AXInsertOutcome(inserted: true, text: payload, inspectedContext: inspectedContext)
            }
            let check = waitForValueChange(element: element, from: valueBefore)
            if check.changed {
                let suffix = check.elapsedMs > 0 ? " (async \(check.elapsedMs)ms)" : ""
                Log.write("insert: ax selectedText\(suffix)")
                saveStrategy(.selectedText, for: cacheKey)
                return AXInsertOutcome(inserted: true, text: payload, inspectedContext: inspectedContext)
            }
            if check.valueAfter != nil {
                Log.write("insert: ax selectedText ignored (value unchanged after \(check.elapsedMs)ms)")
            } else {
                Log.write("insert: ax selectedText unverifiable (AXValue disappeared)")
            }
            return nil
        }

        func tryValue() -> AXInsertOutcome? {
            guard isSettable(element, kAXValueAttribute as CFString),
                  let current = valueBefore,
                  let selection = resolvedSelection else {
                Log.write("insert: ax value unavailable")
                return nil
            }

            let ns = current as NSString
            guard selection.location >= 0,
                  selection.location + selection.length <= ns.length else {
                return nil
            }

            let updated = ns.replacingCharacters(in: selection, with: payload)
            guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, updated as CFString) == .success else {
                Log.write("insert: ax value failed")
                return nil
            }

            // Only treat AXValue as ignored if the field did not change at all even
            // after a short async window; web/Electron editors both normalize
            // whitespace and apply AX mutations asynchronously.
            if updated != current {
                let check = waitForValueChange(element: element, from: current)
                if !check.changed, check.valueAfter == current {
                    Log.write("insert: ax value ignored (value unchanged after \(check.elapsedMs)ms)")
                    return nil
                }
                var caret = CFRange(location: selection.location + (payload as NSString).length, length: 0)
                if let axRange = AXValueCreate(.cfRange, &caret) {
                    AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
                }
                let suffix = check.elapsedMs > 0 ? " (async \(check.elapsedMs)ms)" : ""
                Log.write("insert: ax value\(suffix)")
                saveStrategy(.value, for: cacheKey)
                return AXInsertOutcome(inserted: true, text: payload, inspectedContext: inspectedContext)
            }

            var caret = CFRange(location: selection.location + (payload as NSString).length, length: 0)
            if let axRange = AXValueCreate(.cfRange, &caret) {
                AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
            }
            Log.write("insert: ax value")
            saveStrategy(.value, for: cacheKey)
            return AXInsertOutcome(inserted: true, text: payload, inspectedContext: inspectedContext)
        }

        if hint == .value {
            // Skip AXSelectedText on apps where only AXValue works (saves ~125ms).
            if let outcome = tryValue() { return outcome }
            if let outcome = trySelectedText() { return outcome }
        } else {
            if let outcome = trySelectedText() { return outcome }

            // Re-check before falling back to AXValue: if the async AXSelectedText
            // write landed just after our wait, abort to avoid a duplicate insert.
            if let valueBefore,
               let valueNow = stringAttribute(element, kAXValueAttribute as CFString),
               valueNow != valueBefore {
                Log.write("insert: ax selectedText applied late; skipping ax value")
                saveStrategy(.selectedText, for: cacheKey)
                return AXInsertOutcome(inserted: true, text: payload, inspectedContext: inspectedContext)
            }

            if let outcome = tryValue() { return outcome }
        }

        return AXInsertOutcome(
            inserted: false,
            text: payload,
            inspectedContext: inspectedContext,
            element: element,
            valueBefore: valueBefore,
            cacheKey: cacheKey,
            shouldCacheClipboard: true
        )
    }

    // MARK: - Clipboard paste

    private struct PasteboardSnapshot {
        var items: [[NSPasteboard.PasteboardType: Data]]
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item -> [NSPasteboard.PasteboardType: Data] in
            var stored: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored[type] = data
                }
            }
            return stored
        }
        return PasteboardSnapshot(items: items)
    }

    private static func restore(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard) {
        guard !snapshot.items.isEmpty else { return }
        pasteboard.clearContents()
        let items: [NSPasteboardItem] = snapshot.items.map { stored in
            let item = NSPasteboardItem()
            for (type, data) in stored {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    private static func pasteViaClipboard(
        _ text: String,
        verifyElement: AXUIElement? = nil,
        valueBefore: String? = nil
    ) -> Bool {
        var succeeded = false
        var finished = false
        let started = pasteViaClipboardAsync(
            text,
            verifyElement: verifyElement,
            valueBefore: valueBefore
        ) { ok, _ in
            succeeded = ok
            finished = true
        }
        guard started else { return false }
        let deadline = Date().addingTimeInterval(0.35)
        while !finished && Date() < deadline {
            RunLoop.current.run(mode: .default, before: deadline)
        }
        return finished ? succeeded : true
    }

    @discardableResult
    private static func pasteViaClipboardAsync(
        _ text: String,
        verifyElement: AXUIElement? = nil,
        valueBefore: String? = nil,
        completion: @escaping (_ inserted: Bool, _ usedClipboard: Bool) -> Void
    ) -> Bool {
        // Secure Input blocks synthetic keyboard events. Keep the dictated text
        // in the clipboard so the user can paste it manually.
        if IsSecureEventInputEnabled() {
            copyToClipboard(text)
            Log.write("insert: secure input enabled; clipboard paste skipped")
            completion(false, false)
            return false
        }

        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let savedString = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Standard markers honored by Raycast Clipboard, Maccy, Paste, etc. so
        // temporary dictation fallbacks do not pollute clipboard history.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pasteboard.writeObjects([item])
        let ourChangeCount = pasteboard.changeCount

        let restoreClipboard = {
            // Only restore if nothing else touched the pasteboard since our write.
            guard pasteboard.changeCount == ourChangeCount else { return }
            if !saved.items.isEmpty {
                restore(saved, to: pasteboard)
            } else if let savedString {
                pasteboard.clearContents()
                pasteboard.setString(savedString, forType: .string)
            } else {
                // Clipboard was originally empty; clear our temporary fallback text.
                pasteboard.clearContents()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            // Final late-arrival guard: if an earlier async AX mutation flushed
            // during the 80ms delay, skip Cmd+V to prevent duplicate insertion.
            if let verifyElement,
               let valueBefore,
               let valueNow = stringAttribute(verifyElement, kAXValueAttribute as CFString),
               valueNow != valueBefore {
                Log.write("insert: ax applied late; skipping clipboard paste")
                restoreClipboard()
                completion(true, false)
                return
            }

            let posted = postCommandV()
            Log.write("insert: clipboard paste posted=\(posted)")
            completion(posted, posted)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                restoreClipboard()
            }
        }
        return true
    }

    @discardableResult
    private static func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let keyCodeV = virtualKeyCodeForPaste() ?? CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        return down != nil && up != nil
    }

    /// Resolves the physical key code mapped to `v` in the active keyboard layout
    /// so Cmd+V works on non-QWERTY layouts (Dvorak, Colemak) as well as QWERTY/ЙЦУКЕН.
    private static func virtualKeyCodeForPaste() -> CGKeyCode? {
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawPtr = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawPtr).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        return layoutData.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layoutPtr = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return nil
            }
            for code in 0..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layoutPtr,
                    UInt16(code),
                    UInt16(kUCKeyActionDown),
                    0,
                    keyboardType,
                    UInt32(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState,
                    chars.count,
                    &length,
                    &chars
                )
                if status == noErr, length == 1, chars[0] == 0x76 /* 'v' */ {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }

    // MARK: - Attribute helpers

    private static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value else {
            return nil
        }
        if let string = raw as? String { return string }
        if let attributed = raw as? NSAttributedString { return attributed.string }
        return nil
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &value
        ) == .success,
            let raw = value,
            CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute, &settable) == .success
            && settable.boolValue
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        return (raw as! AXUIElement)
    }

    private static func elementArray(_ element: AXUIElement, _ attribute: CFString) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let array = value as? [AXUIElement] else {
            return nil
        }
        return array
    }

    // MARK: - Diagnostics

    /// `Ruspher --ax-dump` while the target field is focused. Prints roles and
    /// settability flags without dumping the actual text.
    static func dumpFocusedElement() {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let app = frontApp?.localizedName ?? "?"
        print("axTrusted=\(isAccessibilityTrusted()) frontmost=\(app)")

        let frontPID = frontApp?.processIdentifier
        let appElement = frontPID.map {
            AXUIElementCreateApplication($0)
        }

        let focused = focusedElement(pid: frontPID)
        if let element = focused {
            describe(element, prefix: "focused")
        } else if let element = appElement.flatMap({
            elementAttribute($0, kAXFocusedUIElementAttribute as CFString)
        }) {
            describe(element, prefix: "appFocused")
        } else {
            print("focused=nil")
        }

        let window = focused.flatMap {
            elementAttribute($0, kAXWindowAttribute as CFString)
        }
            ?? elementAttribute(AXUIElementCreateSystemWide(), kAXFocusedWindowAttribute as CFString)
            ?? appElement.flatMap { elementAttribute($0, kAXFocusedWindowAttribute as CFString) }
            ?? appElement.flatMap { elementArray($0, kAXWindowsAttribute as CFString)?.first }

        if let window {
            var budget = 600
            walk(window, depth: 0, budget: &budget)
        }
    }

    private static func describe(_ element: AXUIElement, prefix: String) {
        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? "?"
        let subrole = stringAttribute(element, kAXSubroleAttribute as CFString) ?? "-"
        let title = truncate(stringAttribute(element, kAXTitleAttribute as CFString))
        let description = truncate(stringAttribute(element, kAXDescriptionAttribute as CFString))
        let placeholder = truncate(stringAttribute(element, kAXPlaceholderValueAttribute as CFString))
        let valueLength = stringAttribute(element, kAXValueAttribute as CFString)?.count ?? -1
        let selectedLength = stringAttribute(element, kAXSelectedTextAttribute as CFString)?.count ?? -1
        let range = selectedRange(element).map { "\($0.location):\($0.length)" } ?? "-"
        let valueSettable = isSettable(element, kAXValueAttribute as CFString)
        let selectedSettable = isSettable(element, kAXSelectedTextAttribute as CFString)
        let rangeSettable = isSettable(element, kAXSelectedTextRangeAttribute as CFString)
        print("\(prefix) role=\(role) subrole=\(subrole) title=\(title) desc=\(description) placeholder=\(placeholder) valueLen=\(valueLength) selectedLen=\(selectedLength) range=\(range) settable(value=\(valueSettable) selected=\(selectedSettable) range=\(rangeSettable))")
    }

    private static func walk(_ element: AXUIElement, depth: Int, budget: inout Int) {
        guard budget > 0, depth <= 8 else { return }
        budget -= 1

        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? ""
        // Only text inputs and web areas: never dump chat/message titles.
        let interesting = textRoles.contains(role)
            || role == "AXWebArea"
            || isSettable(element, kAXValueAttribute as CFString)
        if interesting {
            describe(element, prefix: String(repeating: "  ", count: depth) + "child")
        }

        guard let children = elementArray(element, kAXChildrenAttribute as CFString) else { return }
        for child in children.prefix(50) {
            walk(child, depth: depth + 1, budget: &budget)
        }
    }

    private static func truncate(_ value: String?, limit: Int = 60) -> String {
        guard let value, !value.isEmpty else { return "-" }
        let clean = value.replacingOccurrences(of: "\n", with: " ")
        return clean.count <= limit ? clean : String(clean.prefix(limit)) + "…"
    }
}
