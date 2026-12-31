import AppKit
import ApplicationServices

extension TextInserter {
    private static let textRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"
    ]

    static func elementBelongsToPID(_ element: AXUIElement, expectedPID: pid_t) -> Bool {
        var elementPID: pid_t = 0
        return AXUIElementGetPid(element, &elementPID) == .success && elementPID == expectedPID
    }

    private static func focusedElement(pid: pid_t?, timeout: Float = 0.8) -> AXUIElement? {
        // Set the messaging timeout on every AX element BEFORE querying it, so a
        // hung target cannot freeze the caller on the default ~6s timeout.
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute as CFString) {
            if let pid {
                // The system-wide focused element can point at another app if
                // focus moved mid-insertion; only trust it when its PID matches.
                if elementBelongsToPID(element, expectedPID: pid) {
                    AXUIElementSetMessagingTimeout(element, timeout)
                    return element
                }
                Log.write("insert: ignoring system focused element from another pid")
            } else {
                AXUIElementSetMessagingTimeout(element, timeout)
                return element
            }
        }

        // Some apps (Telegram/Qt among them) expose no system-wide focused
        // element (or a stale one) but do expose an application-level one.
        guard let pid else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, timeout)
        if let element = elementAttribute(appElement, kAXFocusedUIElementAttribute as CFString) {
            AXUIElementSetMessagingTimeout(element, timeout)
            return element
        }
        return nil
    }

    struct AXInsertOutcome {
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
        timeout: TimeInterval = 0.2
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
    ) -> (preceding: Character?, precedingNonSpace: Character?, following: Character?, precedingBefore: Character?) {
        let ns = value as NSString
        guard selection.location >= 0,
              selection.location + selection.length <= ns.length else {
            return (nil, nil, nil, nil)
        }

        var preceding: Character?
        var precedingNonSpace: Character?
        var precedingBefore: Character?
        if selection.location > 0,
           let prefixRange = Range(NSRange(location: 0, length: selection.location), in: value),
           prefixRange.upperBound > value.startIndex {
            let prevIndex = value.index(before: prefixRange.upperBound)
            preceding = value[prevIndex]
            if prevIndex > value.startIndex {
                precedingBefore = value[value.index(before: prevIndex)]
            }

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

        return (preceding, precedingNonSpace, following, precedingBefore)
    }

    static func insertViaAccessibility(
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
                payload = applyAutoSpace(
                    payload,
                    preceding: context.preceding,
                    following: context.following,
                    precedingBefore: context.precedingBefore
                )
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
            // Check AXValue availability BEFORE writing: if it is unavailable we
            // cannot verify the write, and returning nil after a successful
            // AXSelectedText write would make the caller paste the text a second
            // time via Cmd+V.
            guard let valueBefore else {
                Log.write("insert: ax selectedText skipped (no AXValue to verify write)")
                return nil
            }
            guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, payload as CFString) == .success else {
                Log.write("insert: ax selectedText failed")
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
                if !check.changed {
                    if check.valueAfter == nil {
                        // AXValue was readable before the write but disappeared.
                        // Do not optimistically report success for an unverifiable
                        // write (apps that never expose AXValue never reach this
                        // branch; they go through clipboard fallback).
                        Log.write("insert: ax value unverifiable (AXValue disappeared after write)")
                    } else {
                        Log.write("insert: ax value ignored (value unchanged after \(check.elapsedMs)ms)")
                    }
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

    /// Reads the currently selected text from the focused app via Accessibility
    /// without touching the clipboard. Returns `nil` when nothing is selected or AX is unavailable.
    static func readSelectedText() -> String? {
        guard isAccessibilityTrusted() else { return nil }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let element = focusedElement(pid: frontPID, timeout: 0.4) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.4)
        guard let selected = stringAttribute(element, kAXSelectedTextAttribute as CFString) else {
            return nil
        }
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selected
    }

    // MARK: - Attribute helpers

    static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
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
