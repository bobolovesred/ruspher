import AppKit
import ApplicationServices
import Foundation
import XCTest
@testable import Ruspher

final class HotkeyInsertionFixTests: XCTestCase {
    // MARK: - HotkeyMonitor

    func testTriggerKeyChangeCancelsActiveHoldAndLockedRecording() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption
        let t0 = Date(timeIntervalSince1970: 1_000)

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onRelease = { events.append("release") }
        monitor.onHandsFreeLock = { events.append("lock") }
        monitor.onCancel = {
            events.append("cancel")
            return true
        }

        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        XCTAssertEqual(events, ["press"])
        monitor.triggerKey = .leftOption
        XCTAssertEqual(events, ["press", "cancel"])
        // Old key release after the trigger switch must not produce phantom callbacks.
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.1))
        XCTAssertEqual(events, ["press", "cancel"])

        // Same for hands-free locked state.
        events.removeAll()
        let t1 = t0.addingTimeInterval(5)
        monitor.processFlagsChange(keyCode: TriggerKey.leftOption.keyCode, modifierFlags: [.option], now: t1)
        monitor.processFlagsChange(keyCode: TriggerKey.leftOption.keyCode, modifierFlags: [], now: t1.addingTimeInterval(0.05))
        monitor.processFlagsChange(keyCode: TriggerKey.leftOption.keyCode, modifierFlags: [.option], now: t1.addingTimeInterval(0.15))
        XCTAssertEqual(events, ["press", "release", "press", "lock"])
        monitor.triggerKey = .rightOption
        XCTAssertEqual(events, ["press", "release", "press", "lock", "cancel"])
    }

    func testTriggerKeyChangeFallsBackToReleaseWhenCancelDeclined() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption
        let t0 = Date(timeIntervalSince1970: 1_000)

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onRelease = { events.append("release") }
        monitor.onCancel = {
            events.append("cancel")
            return false
        }

        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        monitor.triggerKey = .leftOption
        XCTAssertEqual(events, ["press", "cancel", "release"])
    }

    func testEscCancelAndResetLockClearQuickTapTimestamps() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption
        let t0 = Date(timeIntervalSince1970: 2_000)

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onRelease = { events.append("release") }
        monitor.onHandsFreeLock = { events.append("lock") }
        monitor.onCancel = { true }

        // First quick tap remembers a quick-tap timestamp.
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.05))
        XCTAssertEqual(events, ["press", "release"])

        // Esc cancellation must wipe the pending double-tap window.
        XCTAssertTrue(monitor.processKeyDown(keyCode: 53, now: t0.addingTimeInterval(0.1)))
        events.removeAll()
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.2))
        XCTAssertEqual(events, ["press"])
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.25))
        XCTAssertEqual(events, ["press", "release"])

        // Direct resetLock() also clears the timestamps.
        events.removeAll()
        let t1 = t0.addingTimeInterval(5)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t1)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t1.addingTimeInterval(0.05))
        monitor.resetLock()
        events.removeAll()
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t1.addingTimeInterval(0.15))
        XCTAssertEqual(events, ["press"])
    }

    func testStopEndsActiveRecordingAndStartIsIdempotent() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption
        let t0 = Date(timeIntervalSince1970: 3_000)

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onRelease = { events.append("release") }
        monitor.onCancel = {
            events.append("cancel")
            return false
        }

        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        XCTAssertEqual(events, ["press"])
        monitor.stop()
        XCTAssertEqual(events, ["press", "cancel", "release"])
        // Release after stop is ignored (no duplicate callback).
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.1))
        XCTAssertEqual(events, ["press", "cancel", "release"])

        // Stopping an idle monitor does nothing.
        events.removeAll()
        monitor.stop()
        XCTAssertTrue(events.isEmpty)

        // Repeated start/stop is safe and does not duplicate monitors.
        monitor.start()
        monitor.start()
        monitor.stop()
        monitor.stop()
        monitor.start()
        events.removeAll()
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(1))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(1.05))
        XCTAssertEqual(events, ["press", "release"])
        monitor.stop()
    }

    func testDoubleTapDurationBoundaryMatchesCoordinatorThreshold() {
        let t0 = Date(timeIntervalSince1970: 4_000)

        // A 0.25s tap counts as quick (coordinator ignores only <= 0.25? it accepts > 0.25),
        // and the second press within 0.40s locks hands-free.
        let atBoundary = HotkeyMonitor()
        atBoundary.triggerKey = .rightOption
        var boundaryEvents: [String] = []
        atBoundary.onPress = { boundaryEvents.append("press") }
        atBoundary.onRelease = { boundaryEvents.append("release") }
        atBoundary.onHandsFreeLock = { boundaryEvents.append("lock") }
        atBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        atBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.25))
        atBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.65))
        XCTAssertEqual(boundaryEvents, ["press", "release", "press", "lock"])

        // 0.251s is not a quick tap, so the next press is a normal press, not a lock.
        let overBoundary = HotkeyMonitor()
        overBoundary.triggerKey = .rightOption
        var overEvents: [String] = []
        overBoundary.onPress = { overEvents.append("press") }
        overBoundary.onRelease = { overEvents.append("release") }
        overBoundary.onHandsFreeLock = { overEvents.append("lock") }
        overBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        overBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.251))
        overBoundary.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.30))
        XCTAssertEqual(overEvents, ["press", "release", "press"])
    }

    func testDoubleTapWindowBoundaryAndRecordingFeedback() {
        let t0 = Date(timeIntervalSince1970: 5_000)

        let inside = HotkeyMonitor()
        inside.triggerKey = .rightOption
        var insideEvents: [String] = []
        inside.onPress = { insideEvents.append("press") }
        inside.onRelease = { insideEvents.append("release") }
        inside.onHandsFreeLock = { insideEvents.append("lock") }
        inside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        inside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.05))
        // 0.39s after release: inside the 0.40s double-tap window.
        inside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.44))
        XCTAssertEqual(insideEvents, ["press", "release", "press", "lock"])

        let outside = HotkeyMonitor()
        outside.triggerKey = .rightOption
        var outsideEvents: [String] = []
        outside.onPress = { outsideEvents.append("press") }
        outside.onRelease = { outsideEvents.append("release") }
        outside.onHandsFreeLock = { outsideEvents.append("lock") }
        outside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        outside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.05))
        // 0.41s after release: just outside the 0.40s double-tap window.
        outside.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.46))
        XCTAssertEqual(outsideEvents, ["press", "release", "press"])

        // Feedback saying the press did not start a recording prevents a hung lock.
        let rejected = HotkeyMonitor()
        rejected.triggerKey = .rightOption
        var rejectedEvents: [String] = []
        rejected.onPress = { rejectedEvents.append("press") }
        rejected.onRelease = { rejectedEvents.append("release") }
        rejected.onHandsFreeLock = { rejectedEvents.append("lock") }
        rejected.didStartRecording = { false }
        rejected.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        rejected.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.05))
        rejected.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.15))
        rejected.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.20))
        XCTAssertEqual(rejectedEvents, ["press", "release", "press"])
        // Next press should still be a normal press, not a phantom lock.
        rejected.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.30))
        XCTAssertEqual(rejectedEvents, ["press", "release", "press", "press"])
    }

    func testStopDuringHandsFreeLockCancelsRecording() {
        let monitor = HotkeyMonitor()
        monitor.triggerKey = .rightOption
        let t0 = Date(timeIntervalSince1970: 6_000)

        var events: [String] = []
        monitor.onPress = { events.append("press") }
        monitor.onRelease = { events.append("release") }
        monitor.onHandsFreeLock = { events.append("lock") }
        monitor.onCancel = {
            events.append("cancel")
            return true
        }

        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0)
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [], now: t0.addingTimeInterval(0.05))
        monitor.processFlagsChange(keyCode: TriggerKey.rightOption.keyCode, modifierFlags: [.option], now: t0.addingTimeInterval(0.15))
        XCTAssertEqual(events, ["press", "release", "press", "lock"])
        monitor.stop()
        XCTAssertEqual(events, ["press", "release", "press", "lock", "cancel"])
    }

    // MARK: - GlobalHotkey

    func testGlobalHotkeyCanRegisterUnregisterAndDeinitSafely() {
        var hotkey: GlobalHotkey? = GlobalHotkey()
        var triggers = 0
        hotkey?.onTrigger = { triggers += 1 }
        hotkey?.setHandler(id: GlobalHotkey.pasteLastID) { triggers += 2 }
        XCTAssertNotNil(hotkey?.onTrigger)
        hotkey?.register()
        hotkey?.unregister()
        hotkey?.unregister()
        hotkey?.register()
        hotkey?.unregister()
        hotkey = nil
        XCTAssertEqual(triggers, 0)
    }

    // MARK: - InsertionStrategyCache

    func testNegativeAndZeroMaxEntriesDoNotCrash() {
        let (defaults, _) = makeTestDefaults(self)
        let negative = InsertionStrategyCache(defaults: defaults, key: "negative", maxEntries: -5)
        negative.save(.value, for: "com.example.negative")
        XCTAssertNil(negative.strategy(for: "com.example.negative"))

        let zero = InsertionStrategyCache(defaults: defaults, key: "zero", maxEntries: 0)
        zero.save(.clipboard, for: "com.example.zero")
        XCTAssertNil(zero.strategy(for: "com.example.zero"))
    }

    func testFutureTimestampIsTreatedAsExpiredAndNotThrottled() {
        let (defaults, _) = makeTestDefaults(self)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var now = t0
        let cache = InsertionStrategyCache(defaults: defaults, now: { now })

        cache.save(.value, for: "com.example.future")
        XCTAssertEqual(cache.strategy(for: "com.example.future"), .value)

        // Clock moves backwards: the entry timestamp is now in the future.
        now = t0.addingTimeInterval(-60)
        XCTAssertNil(cache.strategy(for: "com.example.future"))

        // A future-timestamped existing entry must not block a fresh save.
        now = t0
        cache.save(.value, for: "com.example.future2")
        now = t0.addingTimeInterval(-120)
        cache.save(.value, for: "com.example.future2")
        XCTAssertEqual(cache.strategy(for: "com.example.future2"), .value)
    }

    // MARK: - TextInserter smart case / auto space

    private func withIsolatedInsertionState(_ body: () -> Void) {
        TextInserter.insertionStateLock.lock()
        let oldAt = TextInserter.lastInsertAt
        let oldPID = TextInserter.lastInsertPID
        let oldChar = TextInserter.lastInsertChar
        TextInserter.insertionStateLock.unlock()
        defer {
            TextInserter.insertionStateLock.lock()
            TextInserter.lastInsertAt = oldAt
            TextInserter.lastInsertPID = oldPID
            TextInserter.lastInsertChar = oldChar
            TextInserter.insertionStateLock.unlock()
        }
        body()
    }

    func testRecordInsertionKeepsLastMeaningfulCharacterWithoutTrailingSpace() {
        withIsolatedInsertionState {
            TextInserter.recordInsertion("Hello ", pid: 42)
            TextInserter.insertionStateLock.lock()
            XCTAssertEqual(TextInserter.lastInsertChar, "o")
            TextInserter.insertionStateLock.unlock()

            TextInserter.recordInsertion("Hello\n", pid: 42)
            TextInserter.insertionStateLock.lock()
            XCTAssertEqual(TextInserter.lastInsertChar, "\n")
            TextInserter.insertionStateLock.unlock()
        }
    }

    func testClipboardFallbackAppliesSmartCaseIndependentlyOfAutoSpace() {
        withIsolatedInsertionState {
            let pid: pid_t = 4242
            TextInserter.recordInsertion("Hello ", pid: pid)
            let outcome = TextInserter.AXInsertOutcome(
                inserted: false,
                text: "World",
                inspectedContext: false
            )

            let smartOnly = TextInserter.prepareClipboardText(
                axOutcome: outcome,
                frontPID: pid,
                autoSpace: false,
                smartCase: true,
                protectedTerms: []
            )
            XCTAssertEqual(smartOnly, "world")

            let smartAndSpace = TextInserter.prepareClipboardText(
                axOutcome: outcome,
                frontPID: pid,
                autoSpace: true,
                smartCase: true,
                protectedTerms: []
            )
            XCTAssertEqual(smartAndSpace, " world")

            let spaceOnly = TextInserter.prepareClipboardText(
                axOutcome: outcome,
                frontPID: pid,
                autoSpace: true,
                smartCase: false,
                protectedTerms: []
            )
            XCTAssertEqual(spaceOnly, " World")

            // Inspected AX context is never re-transformed in the fallback.
            let inspected = TextInserter.AXInsertOutcome(
                inserted: false,
                text: "World",
                inspectedContext: true
            )
            XCTAssertEqual(
                TextInserter.prepareClipboardText(
                    axOutcome: inspected,
                    frontPID: pid,
                    autoSpace: true,
                    smartCase: true,
                    protectedTerms: []
                ),
                "World"
            )
        }
    }

    func testSmartCaseLeadingEmojiAndQuotes() {
        XCTAssertEqual(TextInserter.applySmartCase("😀Hello", precedingNonSpace: "а"), "😀hello")
        XCTAssertEqual(TextInserter.applySmartCase("\"Hello", precedingNonSpace: "а"), "\"hello")
        XCTAssertEqual(TextInserter.applySmartCase("'Hello", precedingNonSpace: "а"), "'hello")
        XCTAssertEqual(TextInserter.applySmartCase("😀API", precedingNonSpace: "а"), "😀API")
        XCTAssertEqual(TextInserter.applySmartCase("\"I'm ready", precedingNonSpace: "а"), "\"I'm ready")
        XCTAssertEqual(TextInserter.applySmartCase("\"Hello\"", precedingNonSpace: "."), "\"Hello\"")
        XCTAssertEqual(TextInserter.applySmartCase("3D", precedingNonSpace: "а"), "3D")
        XCTAssertEqual(
            TextInserter.applySmartCase("\"Go, let's ship\"", precedingNonSpace: "а", protectedTerms: ["Go"]),
            "\"Go, let's ship\""
        )
        XCTAssertEqual(
            TextInserter.applySmartCase("\"Good morning\"", precedingNonSpace: "а", protectedTerms: ["Go"]),
            "\"good morning\""
        )
    }

    func testAutoSpaceClosingQuotesAreNotTreatedAsOpeningOnly() {
        // Trailing straight quote closing a phrase gets a space before next word.
        XCTAssertEqual(
            TextInserter.applyAutoSpace("\"Hello\"", preceding: nil, following: "м"),
            "\"Hello\" "
        )
        // Trailing straight quote that opens a phrase stays attached to the next word.
        XCTAssertEqual(
            TextInserter.applyAutoSpace("He said \"", preceding: nil, following: "м"),
            "He said \""
        )
        // Closing quote before inserted text gets a leading space...
        XCTAssertEqual(
            TextInserter.applyAutoSpace("world", preceding: "\"", following: nil, precedingBefore: "i"),
            " world"
        )
        // ...while an opening quote does not.
        XCTAssertEqual(
            TextInserter.applyAutoSpace("Hello", preceding: "\"", following: nil, precedingBefore: " "),
            "Hello"
        )
        // Typographic closing quotes attach to preceding text and separate from following letters.
        XCTAssertEqual(TextInserter.applyAutoSpace("”", preceding: "a", following: nil), "”")
        XCTAssertEqual(TextInserter.applyAutoSpace("“Hello”", preceding: nil, following: "м"), "“Hello” ")
    }

    // MARK: - Clipboard/insertion pure logic

    func testFocusedAppPIDRevalidationBeforePaste() {
        XCTAssertTrue(TextInserter.shouldPostPaste(expectedPID: 100, currentPID: 100))
        XCTAssertFalse(TextInserter.shouldPostPaste(expectedPID: 100, currentPID: 101))
        XCTAssertFalse(TextInserter.shouldPostPaste(expectedPID: nil, currentPID: 100))
        XCTAssertFalse(TextInserter.shouldPostPaste(expectedPID: 100, currentPID: nil))
    }

    func testAccessibilityElementPIDMatching() {
        let ownPID = getpid()
        let appElement = AXUIElementCreateApplication(ownPID)
        XCTAssertTrue(TextInserter.elementBelongsToPID(appElement, expectedPID: ownPID))
        XCTAssertFalse(TextInserter.elementBelongsToPID(appElement, expectedPID: ownPID + 1))
    }

    func testOverlappingClipboardPasteSessionsKeepOriginalSnapshotUntilLastRestore() {
        var tracker = ClipboardPasteSessionTracker()

        // First paste snapshots the user's clipboard (changeCount 10 -> 11).
        XCTAssertEqual(tracker.begin(currentChangeCount: 10), .captureCurrentSnapshot)
        tracker.recordOwnedWrite(changeCount: 11)
        let firstID = tracker.sessionID
        XCTAssertNotNil(firstID)
        let firstGeneration = tracker.generation
        XCTAssertTrue(tracker.ownsCurrentChange(sessionID: firstID!, generation: firstGeneration, currentChangeCount: 11))

        // Overlapping second paste sees our temporary clipboard (11 -> 12) and
        // must reuse the original snapshot instead of snapshotting temp text.
        XCTAssertEqual(tracker.begin(currentChangeCount: 11), .keepExistingSnapshot)
        tracker.recordOwnedWrite(changeCount: 12)
        let secondGeneration = tracker.generation
        XCTAssertEqual(tracker.sessionID, firstID)
        XCTAssertGreaterThan(secondGeneration, firstGeneration)

        // First paste's deferred restore is stale and must not touch the clipboard.
        XCTAssertFalse(tracker.isCurrent(sessionID: firstID!, generation: firstGeneration))
        XCTAssertFalse(tracker.ownsCurrentChange(sessionID: firstID!, generation: firstGeneration, currentChangeCount: 12))
        tracker.finish(sessionID: firstID!, generation: firstGeneration)
        XCTAssertTrue(tracker.isCurrent(sessionID: firstID!, generation: secondGeneration))

        // Only the latest paste restores the shared original snapshot.
        XCTAssertTrue(tracker.ownsCurrentChange(sessionID: firstID!, generation: secondGeneration, currentChangeCount: 12))
        tracker.finish(sessionID: firstID!, generation: secondGeneration)
        XCTAssertNil(tracker.sessionID)
        XCTAssertEqual(tracker.begin(currentChangeCount: 12), .captureCurrentSnapshot)
    }

    func testClipboardPasteSessionDoesNotRestoreOverExternalClipboardChange() {
        var tracker = ClipboardPasteSessionTracker()
        XCTAssertEqual(tracker.begin(currentChangeCount: 20), .captureCurrentSnapshot)
        tracker.recordOwnedWrite(changeCount: 21)
        let id = tracker.sessionID!
        let generation = tracker.generation

        // User/system modified the pasteboard after our temporary write.
        XCTAssertFalse(tracker.ownsCurrentChange(sessionID: id, generation: generation, currentChangeCount: 25))
        tracker.finish(sessionID: id, generation: generation)
        XCTAssertNil(tracker.sessionID)

        // Next paste takes a fresh snapshot of the current clipboard.
        XCTAssertEqual(tracker.begin(currentChangeCount: 25), .captureCurrentSnapshot)
        XCTAssertNotEqual(tracker.sessionID, nil)
    }
}
