import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Pure state machine shared by overlapping clipboard paste cycles.
///
/// A pasted fallback keeps the user's original pasteboard content aside and
/// restores it after the target app has consumed Cmd+V. If a second paste
/// starts before that restore, it must reuse the original snapshot instead of
/// snapshotting the first paste's temporary text, and only the latest paste may
/// restore the clipboard.
struct ClipboardPasteSessionTracker {
    enum BeginAction: Equatable {
        case captureCurrentSnapshot
        case keepExistingSnapshot
    }

    private(set) var sessionID: UUID?
    private(set) var generation: Int = 0
    private(set) var ownedChangeCount: Int = 0

    mutating func begin(currentChangeCount: Int) -> BeginAction {
        if sessionID != nil, ownedChangeCount == currentChangeCount {
            generation += 1
            return .keepExistingSnapshot
        }
        sessionID = UUID()
        generation = 1
        ownedChangeCount = currentChangeCount
        return .captureCurrentSnapshot
    }

    mutating func recordOwnedWrite(changeCount: Int) {
        ownedChangeCount = changeCount
    }

    func isCurrent(sessionID: UUID, generation: Int) -> Bool {
        self.sessionID == sessionID && self.generation == generation
    }

    func ownsCurrentChange(sessionID: UUID, generation: Int, currentChangeCount: Int) -> Bool {
        isCurrent(sessionID: sessionID, generation: generation)
            && ownedChangeCount == currentChangeCount
    }

    mutating func finish(sessionID: UUID, generation: Int) {
        guard isCurrent(sessionID: sessionID, generation: generation) else { return }
        self.sessionID = nil
        self.generation = 0
        ownedChangeCount = 0
    }
}

extension TextInserter {
    fileprivate struct PasteboardSnapshot {
        /// Data copy of every pasteboard item/type.
        ///
        /// Limitation: `NSPasteboardItem.data(forType:)` materializes lazy and
        /// promised providers and copies the whole clipboard synchronously on
        /// the calling thread. This only runs for the clipboard fallback, and
        /// overlapping pastes share a single snapshot, but large clipboard
        /// payloads can still cause a short main-thread copy.
        var items: [[NSPasteboard.PasteboardType: Data]]
    }

    fileprivate struct SavedClipboardSnapshot {
        let snapshot: PasteboardSnapshot
        let savedString: String?
    }

    fileprivate struct PasteOutcome {
        let inserted: Bool
        let usedClipboard: Bool
        let copiedPreparedText: Bool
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

    /// Internal (not private) so regression tests can verify smart-case and
    /// auto-space preparation without touching the real pasteboard.
    static func prepareClipboardText(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> String {
        var clipboardText = axOutcome.text
        guard !axOutcome.inspectedContext else { return clipboardText }

        insertionStateLock.lock()
        let prevPID = lastInsertPID
        let prevAt = lastInsertAt
        let prevChar = lastInsertChar
        insertionStateLock.unlock()

        guard let frontPID,
              let lastPID = prevPID, lastPID == frontPID,
              let lastAt = prevAt, Date().timeIntervalSince(lastAt) < 12 else {
            return clipboardText
        }
        if smartCase {
            clipboardText = applySmartCase(
                clipboardText,
                precedingNonSpace: prevChar,
                protectedTerms: protectedTerms
            )
        }
        if autoSpace {
            clipboardText = applyAutoSpace(clipboardText, preceding: prevChar, following: nil)
        }
        return clipboardText
    }

    static func finalizeInsertSyncResult(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> InsertResult {
        if axOutcome.inserted {
            recordInsertion(axOutcome.text, pid: frontPID)
            return InsertResult(
                inserted: true,
                preparedText: axOutcome.text,
                copiedToClipboard: false,
                usedClipboard: false
            )
        }

        let clipboardText = prepareClipboardText(
            axOutcome: axOutcome,
            frontPID: frontPID,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        )

        Log.write("insert: falling back to clipboard")
        let outcome = pasteViaClipboard(
            clipboardText,
            expectedPID: frontPID,
            verifyElement: axOutcome.element,
            valueBefore: axOutcome.valueBefore
        )
        if outcome.inserted {
            recordInsertion(outcome.usedClipboard ? clipboardText : axOutcome.text, pid: frontPID)
            if outcome.usedClipboard, axOutcome.shouldCacheClipboard {
                saveStrategy(.clipboard, for: axOutcome.cacheKey)
            }
        }
        return InsertResult(
            inserted: outcome.inserted,
            preparedText: clipboardText,
            copiedToClipboard: outcome.copiedPreparedText,
            usedClipboard: outcome.usedClipboard
        )
    }

    static func finalizeInsertSync(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String]
    ) -> Bool {
        finalizeInsertSyncResult(
            axOutcome: axOutcome,
            frontPID: frontPID,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        ).inserted
    }

    static func finalizeInsertAsyncResult(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String],
        completion: @escaping (InsertResult) -> Void
    ) {
        if axOutcome.inserted {
            recordInsertion(axOutcome.text, pid: frontPID)
            completion(InsertResult(
                inserted: true,
                preparedText: axOutcome.text,
                copiedToClipboard: false,
                usedClipboard: false
            ))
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
        _ = pasteViaClipboardAsync(
            clipboardText,
            expectedPID: frontPID,
            verifyElement: axOutcome.element,
            valueBefore: axOutcome.valueBefore
        ) { outcome in
            if outcome.inserted {
                recordInsertion(outcome.usedClipboard ? clipboardText : axOutcome.text, pid: frontPID)
                if outcome.usedClipboard, axOutcome.shouldCacheClipboard {
                    saveStrategy(.clipboard, for: axOutcome.cacheKey)
                }
            }
            completion(InsertResult(
                inserted: outcome.inserted,
                preparedText: clipboardText,
                copiedToClipboard: outcome.copiedPreparedText,
                usedClipboard: outcome.usedClipboard
            ))
        }
    }

    static func finalizeInsertAsync(
        axOutcome: AXInsertOutcome,
        frontPID: pid_t?,
        autoSpace: Bool,
        smartCase: Bool,
        protectedTerms: [String],
        completion: @escaping (Bool) -> Void
    ) {
        finalizeInsertAsyncResult(
            axOutcome: axOutcome,
            frontPID: frontPID,
            autoSpace: autoSpace,
            smartCase: smartCase,
            protectedTerms: protectedTerms
        ) { result in
            completion(result.inserted)
        }
    }

    static func recordInsertion(_ text: String, pid: pid_t?) {
        insertionStateLock.lock()
        lastInsertAt = Date()
        lastInsertPID = pid
        // Keep the last meaningful character: applyAutoSpace may append a
        // trailing space that must not disable smart-case on the next fallback.
        // Newlines are preserved because they are sentence enders for smart-case.
        lastInsertChar = text.last(where: { $0 != " " && $0 != "\t" })
        insertionStateLock.unlock()
    }

    /// True only when the app that was frontmost when the insertion started is
    /// still frontmost. Prevents pasting dictated text into another app after a
    /// focus change during the async AX checks/delay.
    static func shouldPostPaste(expectedPID: pid_t?, currentPID: pid_t?) -> Bool {
        guard let expectedPID, let currentPID else { return false }
        return expectedPID == currentPID
    }

    private static func pasteViaClipboard(
        _ text: String,
        expectedPID: pid_t?,
        verifyElement: AXUIElement? = nil,
        valueBefore: String? = nil
    ) -> PasteOutcome {
        guard Thread.isMainThread else {
            var outcome = PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false)
            DispatchQueue.main.sync {
                outcome = pasteViaClipboardOnMain(
                    text,
                    expectedPID: expectedPID,
                    verifyElement: verifyElement,
                    valueBefore: valueBefore
                )
            }
            return outcome
        }
        return pasteViaClipboardOnMain(
            text,
            expectedPID: expectedPID,
            verifyElement: verifyElement,
            valueBefore: valueBefore
        )
    }

    private static func pasteViaClipboardOnMain(
        _ text: String,
        expectedPID: pid_t?,
        verifyElement: AXUIElement?,
        valueBefore: String?
    ) -> PasteOutcome {
        // Secure Input blocks synthetic keyboard events. Keep the dictated text
        // in the clipboard so the user can paste it manually.
        if IsSecureEventInputEnabled() {
            copyToClipboard(text)
            Log.write("insert: secure input enabled; clipboard paste skipped")
            return PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: true)
        }

        guard shouldPostPaste(
            expectedPID: expectedPID,
            currentPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
        ) else {
            Log.write("insert: focus changed before clipboard fallback; aborting")
            return PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false)
        }

        let operation = beginTemporaryClipboardWrite(text)

        // Final late-arrival guard: let an earlier async AX mutation flush
        // before posting Cmd+V to prevent duplicate insertion.
        let delayDeadline = Date().addingTimeInterval(0.08)
        while Date() < delayDeadline {
            RunLoop.current.run(mode: .default, before: delayDeadline)
        }

        if let verifyElement,
           let valueBefore,
           let valueNow = stringAttribute(verifyElement, kAXValueAttribute as CFString),
           valueNow != valueBefore {
            Log.write("insert: ax applied late; skipping clipboard paste")
            _ = restoreTemporaryClipboard(
                sessionID: operation.sessionID,
                generation: operation.generation,
                pasteboard: operation.pasteboard
            )
            return PasteOutcome(inserted: true, usedClipboard: false, copiedPreparedText: false)
        }

        guard shouldPostPaste(
            expectedPID: expectedPID,
            currentPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
        ) else {
            Log.write("insert: focus changed before paste; restoring clipboard")
            _ = restoreTemporaryClipboard(
                sessionID: operation.sessionID,
                generation: operation.generation,
                pasteboard: operation.pasteboard
            )
            return PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false)
        }

        let posted = postCommandV()
        Log.write("insert: clipboard paste posted=\(posted)")
        guard posted else {
            _ = restoreTemporaryClipboard(
                sessionID: operation.sessionID,
                generation: operation.generation,
                pasteboard: operation.pasteboard
            )
            return PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false)
        }

        scheduleClipboardRestore(
            sessionID: operation.sessionID,
            generation: operation.generation,
            pasteboard: operation.pasteboard,
            verifyElement: verifyElement,
            valueBefore: valueBefore
        )
        return PasteOutcome(inserted: true, usedClipboard: true, copiedPreparedText: false)
    }

    @discardableResult
    private static func pasteViaClipboardAsync(
        _ text: String,
        expectedPID: pid_t?,
        verifyElement: AXUIElement? = nil,
        valueBefore: String? = nil,
        completion: @escaping (PasteOutcome) -> Void
    ) -> Bool {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                _ = pasteViaClipboardAsync(
                    text,
                    expectedPID: expectedPID,
                    verifyElement: verifyElement,
                    valueBefore: valueBefore,
                    completion: completion
                )
            }
            return true
        }

        // Secure Input blocks synthetic keyboard events. Keep the dictated text
        // in the clipboard so the user can paste it manually.
        if IsSecureEventInputEnabled() {
            copyToClipboard(text)
            Log.write("insert: secure input enabled; clipboard paste skipped")
            completion(PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: true))
            return false
        }

        guard shouldPostPaste(
            expectedPID: expectedPID,
            currentPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
        ) else {
            Log.write("insert: focus changed before clipboard fallback; aborting")
            completion(PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false))
            return false
        }

        let operation = beginTemporaryClipboardWrite(text)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            // Final late-arrival guard: if an earlier async AX mutation flushed
            // during the 80ms delay, skip Cmd+V to prevent duplicate insertion.
            if let verifyElement,
               let valueBefore,
               let valueNow = stringAttribute(verifyElement, kAXValueAttribute as CFString),
               valueNow != valueBefore {
                Log.write("insert: ax applied late; skipping clipboard paste")
                _ = restoreTemporaryClipboard(
                    sessionID: operation.sessionID,
                    generation: operation.generation,
                    pasteboard: operation.pasteboard
                )
                completion(PasteOutcome(inserted: true, usedClipboard: false, copiedPreparedText: false))
                return
            }

            guard shouldPostPaste(
                expectedPID: expectedPID,
                currentPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
            ) else {
                Log.write("insert: focus changed before paste; restoring clipboard")
                _ = restoreTemporaryClipboard(
                    sessionID: operation.sessionID,
                    generation: operation.generation,
                    pasteboard: operation.pasteboard
                )
                completion(PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false))
                return
            }

            let posted = postCommandV()
            Log.write("insert: clipboard paste posted=\(posted)")
            guard posted else {
                _ = restoreTemporaryClipboard(
                    sessionID: operation.sessionID,
                    generation: operation.generation,
                    pasteboard: operation.pasteboard
                )
                completion(PasteOutcome(inserted: false, usedClipboard: false, copiedPreparedText: false))
                return
            }
            completion(PasteOutcome(inserted: true, usedClipboard: true, copiedPreparedText: false))
            scheduleClipboardRestore(
                sessionID: operation.sessionID,
                generation: operation.generation,
                pasteboard: operation.pasteboard,
                verifyElement: verifyElement,
                valueBefore: valueBefore
            )
        }
        return true
    }

    private static func beginTemporaryClipboardWrite(
        _ text: String
    ) -> (sessionID: UUID, generation: Int, pasteboard: NSPasteboard, changeCount: Int) {
        let pasteboard = NSPasteboard.general
        clipboardSessionLock.lock()
        defer { clipboardSessionLock.unlock() }

        let action = clipboardSessionTracker.begin(currentChangeCount: pasteboard.changeCount)
        if action == .captureCurrentSnapshot {
            savedClipboardForSession = SavedClipboardSnapshot(
                snapshot: snapshot(pasteboard),
                savedString: pasteboard.string(forType: .string)
            )
        }

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Standard markers honored by Raycast Clipboard, Maccy, Paste, etc. so
        // temporary dictation fallbacks do not pollute clipboard history.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pasteboard.writeObjects([item])
        let ourChangeCount = pasteboard.changeCount
        clipboardSessionTracker.recordOwnedWrite(changeCount: ourChangeCount)
        let sessionID = clipboardSessionTracker.sessionID!
        let generation = clipboardSessionTracker.generation
        return (sessionID, generation, pasteboard, ourChangeCount)
    }

    @discardableResult
    private static func restoreTemporaryClipboard(
        sessionID: UUID,
        generation: Int,
        pasteboard: NSPasteboard
    ) -> Bool {
        clipboardSessionLock.lock()
        defer { clipboardSessionLock.unlock() }

        guard clipboardSessionTracker.isCurrent(sessionID: sessionID, generation: generation) else {
            // A newer paste owns the shared session; its restore will run later.
            return false
        }
        defer {
            clipboardSessionTracker.finish(sessionID: sessionID, generation: generation)
            savedClipboardForSession = nil
        }

        // Only restore if nothing else touched the pasteboard since our write.
        guard pasteboard.changeCount == clipboardSessionTracker.ownedChangeCount else {
            return false
        }
        guard let saved = savedClipboardForSession else { return false }
        if !saved.snapshot.items.isEmpty {
            restore(saved.snapshot, to: pasteboard)
        } else if let savedString = saved.savedString {
            pasteboard.clearContents()
            pasteboard.setString(savedString, forType: .string)
        } else {
            // Clipboard was originally empty; clear our temporary fallback text.
            pasteboard.clearContents()
        }
        return true
    }

    private static func scheduleClipboardRestore(
        sessionID: UUID,
        generation: Int,
        pasteboard: NSPasteboard,
        verifyElement: AXUIElement?,
        valueBefore: String?,
        attempt: Int = 0,
        startedAt: Date = Date()
    ) {
        let delay: TimeInterval = attempt == 0 ? 1.2 : 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            clipboardSessionLock.lock()
            let stillCurrent = clipboardSessionTracker.isCurrent(sessionID: sessionID, generation: generation)
            clipboardSessionLock.unlock()
            guard stillCurrent else { return }

            // If the target's AX value still equals the pre-insert value, a busy
            // app may not have consumed Cmd+V yet; defer restore for a bounded
            // window instead of overwriting the temporary text too early.
            if let verifyElement,
               let valueBefore,
               Date().timeIntervalSince(startedAt) < 3.0,
               let valueNow = stringAttribute(verifyElement, kAXValueAttribute as CFString),
               valueNow == valueBefore {
                scheduleClipboardRestore(
                    sessionID: sessionID,
                    generation: generation,
                    pasteboard: pasteboard,
                    verifyElement: verifyElement,
                    valueBefore: valueBefore,
                    attempt: attempt + 1,
                    startedAt: startedAt
                )
                return
            }
            _ = restoreTemporaryClipboard(
                sessionID: sessionID,
                generation: generation,
                pasteboard: pasteboard
            )
        }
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

private let clipboardSessionLock = NSLock()
private var clipboardSessionTracker = ClipboardPasteSessionTracker()
private var savedClipboardForSession: TextInserter.SavedClipboardSnapshot?
