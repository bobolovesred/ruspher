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

    @discardableResult
    static func insert(_ text: String) -> Bool {
        guard !text.isEmpty else { return true }
        guard isAccessibilityTrusted() else {
            Log.write("insert: accessibility not granted")
            return false
        }
        if insertViaAccessibility(text) { return true }
        Log.write("insert: falling back to clipboard")
        return pasteViaClipboard(text)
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

    private static func focusedElement() -> AXUIElement? {
        // Some apps (Telegram/Qt among them) expose no system-wide focused
        // element but do expose an application-level one.
        let system = AXUIElementCreateSystemWide()
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute as CFString) {
            return element
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        return elementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
    }

    private static func insertViaAccessibility(_ text: String) -> Bool {
        guard let element = focusedElement() else {
            Log.write("insert target: no focused element")
            return false
        }

        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? "?"
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        Log.write("insert target: app=\(app) role=\(role)")

        // Do not write into a focused window/group/list item. Clipboard paste is
        // both safer and more likely to work there.
        guard textRoles.contains(role) else {
            Log.write("insert: focused element is not a text field")
            return false
        }

        let valueBefore = stringAttribute(element, kAXValueAttribute as CFString)

        // Only touch AXSelectedText when the app admits it is settable. Qt apps
        // (Telegram) report success for the write but silently ignore it.
        if isSettable(element, kAXSelectedTextAttribute as CFString) {
            if AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
                Log.write("insert: ax selectedText")
                return true
            }
            Log.write("insert: ax selectedText failed")
        } else {
            Log.write("insert: ax selectedText not settable")
        }

        // Fallback: splice into the whole value at the current selection.
        guard isSettable(element, kAXValueAttribute as CFString), let current = valueBefore else {
            Log.write("insert: ax value unavailable")
            return false
        }

        var selection = NSRange(location: (current as NSString).length, length: 0)
        if let range = selectedRange(element) {
            selection = NSRange(location: range.location, length: range.length)
        }

        let ns = current as NSString
        guard selection.location >= 0,
              selection.location + selection.length <= ns.length else {
            return false
        }

        let updated = ns.replacingCharacters(in: selection, with: text)
        guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, updated as CFString) == .success else {
            Log.write("insert: ax value failed")
            return false
        }

        if let valueAfter = stringAttribute(element, kAXValueAttribute as CFString), valueAfter != updated {
            Log.write("insert: ax value ignored (value mismatch)")
            return false
        }

        var caret = CFRange(location: selection.location + (text as NSString).length, length: 0)
        if let axRange = AXValueCreate(.cfRange, &caret) {
            AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
        }
        Log.write("insert: ax value")
        return true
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

    private static func pasteViaClipboard(_ text: String) -> Bool {
        // Secure Input blocks synthetic keyboard events. Keep the dictated text
        // in the clipboard so the user can paste it manually.
        if IsSecureEventInputEnabled() {
            copyToClipboard(text)
            Log.write("insert: secure input enabled; clipboard paste skipped")
            return false
        }

        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let savedString = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            let posted = postCommandV()
            Log.write("insert: clipboard paste posted=\(posted)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                // Only restore if nothing else has replaced our text.
                if pasteboard.string(forType: .string) == text {
                    if saved.items.isEmpty, let savedString {
                        pasteboard.clearContents()
                        pasteboard.setString(savedString, forType: .string)
                    } else {
                        restore(saved, to: pasteboard)
                    }
                }
            }
        }
        return true
    }

    @discardableResult
    private static func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let keyCodeV: CGKeyCode = 0x09
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        return down != nil && up != nil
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
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        print("axTrusted=\(isAccessibilityTrusted()) frontmost=\(app)")

        let appElement = NSWorkspace.shared.frontmostApplication.map {
            AXUIElementCreateApplication($0.processIdentifier)
        }

        if let element = focusedElement() {
            describe(element, prefix: "focused")
        } else if let element = appElement.flatMap({
            elementAttribute($0, kAXFocusedUIElementAttribute as CFString)
        }) {
            describe(element, prefix: "appFocused")
        } else {
            print("focused=nil")
        }

        let window = focusedElement().flatMap {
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
