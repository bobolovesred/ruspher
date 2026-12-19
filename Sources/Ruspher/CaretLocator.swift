import AppKit
import ApplicationServices

/// Finds the on-screen rectangle of the text caret in the focused app, so the
/// pill can appear right where the user is typing.
enum CaretLocator {
    private static let axTimeoutSeconds: Float = 0.2

    static func caretRect() -> CGRect? {
        guard let element = focusedElement() else { return nil }
        AXUIElementSetMessagingTimeout(element, axTimeoutSeconds)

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
        AXUIElementSetMessagingTimeout(system, axTimeoutSeconds)
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute as CFString) {
            return element
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)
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
    static func cocoaRect(fromAX rect: CGRect, screenFrames: [CGRect] = NSScreen.screens.map(\.frame)) -> CGRect? {
        guard let primary = screenFrames.first(where: { $0.origin == .zero }) ?? screenFrames.first else {
            return nil
        }
        let primaryHeight = primary.height
        let axPoint = CGPoint(x: rect.midX, y: rect.midY)

        for frame in screenFrames {
            let axFrame = CGRect(
                x: frame.minX,
                y: primaryHeight - frame.maxY,
                width: frame.width,
                height: frame.height
            )
            if axFrame.contains(axPoint) {
                return CGRect(
                    x: rect.minX,
                    y: primaryHeight - rect.maxY,
                    width: rect.width,
                    height: rect.height
                )
            }
        }
        return nil
    }
}
