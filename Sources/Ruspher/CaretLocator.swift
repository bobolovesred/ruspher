import AppKit
import ApplicationServices

/// Finds the on-screen rectangle of the text caret in the focused app, so the
/// pill can appear right where the user is typing.
enum CaretLocator {
    static func caretRect() -> CGRect? {
        guard let element = focusedElement() else { return nil }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRaw = rangeRef,
              CFGetTypeID(rangeRaw) == AXValueGetTypeID() else {
            return nil
        }

        var range = CFRange()
        guard AXValueGetValue(rangeRaw as! AXValue, .cfRange, &range),
              let rangeValue = AXValueCreate(.cfRange, &range) else {
            return nil
        }

        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsRef
        ) == .success,
            let boundsRaw = boundsRef,
            CFGetTypeID(boundsRaw) == AXValueGetTypeID() else {
            return nil
        }

        var axRect = CGRect.zero
        guard AXValueGetValue(boundsRaw as! AXValue, .cgRect, &axRect) else { return nil }
        guard axRect.width > 1 || axRect.height > 1 else { return nil }

        return cocoaRect(fromAX: axRect)
    }

    private static func focusedElement() -> AXUIElement? {
        // Telegram/Qt exposes no system-wide focused element; fall back to the
        // frontmost application's own focused element.
        let system = AXUIElementCreateSystemWide()
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute as CFString) {
            return element
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        return elementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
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

    /// AX uses top-left origin on the primary display; AppKit uses bottom-left.
    private static func cocoaRect(fromAX rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
            return nil
        }
        let primaryHeight = primary.frame.height
        let axPoint = CGPoint(x: rect.midX, y: rect.midY)

        for screen in NSScreen.screens {
            let axFrame = CGRect(
                x: screen.frame.minX,
                y: primaryHeight - screen.frame.maxY,
                width: screen.frame.width,
                height: screen.frame.height
            )
            if axFrame.contains(axPoint) {
                return CGRect(
                    x: rect.minX,
                    y: screen.frame.maxY - rect.maxY,
                    width: rect.width,
                    height: rect.height
                )
            }
        }
        return nil
    }
}
