import AppKit
import ApplicationServices
import Carbon.HIToolbox

extension TextInserter {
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

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func prepareClipboardText(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> String {
        var clipboardText = axOutcome.text
        insertionStateLock.lock()
        let prevPID = lastInsertPID
        let prevAt = lastInsertAt
        let prevChar = lastInsertChar
        insertionStateLock.unlock()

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

    static func finalizeInsertSync(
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

    static func finalizeInsertAsync(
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
        insertionStateLock.lock()
        lastInsertAt = Date()
        lastInsertPID = pid
        lastInsertChar = text.last
        insertionStateLock.unlock()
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
}
