import Foundation
import XCTest
@testable import Ruspher

final class DictationFixTests: XCTestCase {
    // MARK: - Operation tokens / recording context

    func testOperationContextsAreIndependent() {
        let first = OperationContext(kind: .dictation, ownsRecovery: true)
        let second = OperationContext(kind: .translateLast)

        XCTAssertNotEqual(first.id, second.id)
        XCTAssertTrue(first.ownsRecovery)
        XCTAssertFalse(first.hitRecordingLimit)
        XCTAssertFalse(second.ownsRecovery)
        XCTAssertFalse(second.hitRecordingLimit)

        first.hitRecordingLimit = true
        XCTAssertTrue(first.hitRecordingLimit)
        XCTAssertFalse(second.hitRecordingLimit)
    }

    func testRecordingSessionTrackLimitAndRecorderTokenPerSession() {
        let session = RecordingSession(
            startedAt: Date(),
            appName: "Editor",
            bundleID: "com.example.editor",
            translateMode: false,
            commandMode: false,
            selectedText: nil
        )
        XCTAssertNil(session.recordingToken)
        XCTAssertFalse(session.hitRecordingLimit)

        let next = RecordingSession(
            startedAt: Date(),
            appName: "Browser",
            bundleID: nil,
            translateMode: true,
            commandMode: false,
            selectedText: nil
        )
        XCTAssertFalse(next.hitRecordingLimit)
        XCTAssertNil(next.recordingToken)
    }

    func testCancellationFlagCanBeCancelledOnceAndStaysCancelled() {
        let flag = CancellationFlag()
        XCTAssertFalse(flag.isCancelled)
        flag.cancel()
        flag.cancel()
        XCTAssertTrue(flag.isCancelled)
    }

    // MARK: - TextTransformRunner

    func testRunnerCallbacksRunOnMainThread() async {
        let runner = TextTransformRunner()
        let finished = expectation(description: "finished")
        var wasMainThread = false

        runner.run(
            logPrefix: "test-main",
            operation: { "ok" },
            onSuccess: { _ in
                wasMainThread = Thread.isMainThread
                finished.fulfill()
            },
            onFailure: { _ in XCTFail("unexpected failure") }
        )

        await fulfillment(of: [finished], timeout: 1)
        XCTAssertTrue(wasMainThread)
        XCTAssertFalse(runner.hasActiveTask)
    }

    func testRunnerDeinitCancelsActiveTaskAndSuppressesCallbacks() async {
        let callbackFired = expectation(description: "no callbacks after deinit")
        callbackFired.isInverted = true
        let started = expectation(description: "operation started")
        var runner: TextTransformRunner? = TextTransformRunner()

        runner?.run(
            logPrefix: "deinit",
            operation: {
                started.fulfill()
                try await Task.sleep(nanoseconds: 150_000_000)
                return "late"
            },
            onSuccess: { _ in callbackFired.fulfill() },
            onCancellation: { callbackFired.fulfill() },
            onFailure: { _ in callbackFired.fulfill() }
        )

        await fulfillment(of: [started], timeout: 1)
        runner = nil
        await fulfillment(of: [callbackFired], timeout: 0.3)
    }

    // MARK: - Overlay message tokens

    @MainActor
    func testOverlayRepeatedIdenticalMessageIsNotHiddenByPreviousTimer() async throws {
        let controller = OverlayController()
        controller.setup()

        controller.message("same", autoHide: 0.10)
        try await Task.sleep(nanoseconds: 30_000_000)
        controller.message("same", autoHide: 0.35)

        // Past the original 0.10s deadline, but the second message's timer is
        // still alive and must keep the overlay visible.
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(controller.model.state, .message)

        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(controller.model.state, .hidden)
    }

    func testOverlayMessageTokenIncrementsForIdenticalText() {
        let controller = OverlayController()
        controller.message("same", autoHide: 5)
        let firstID = controller.model.messageID
        controller.message("same", autoHide: 5)
        XCTAssertGreaterThan(controller.model.messageID, firstID)
        controller.hide()
    }

    // MARK: - CrashRecoveryStore

    private func temporaryRecoveryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ruspher-recovery-fix-\(UUID().uuidString)")
    }

    func testCrashRecoveryStoreIsSynchronizedWithoutExplicitFlush() {
        let dir = temporaryRecoveryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CrashRecoveryStore(directory: dir)

        let samples: [Float] = [0.25, -0.5, 1.0]
        store.save(samples16k: samples, duration: 1.25, appName: "Notes")

        XCTAssertTrue(store.hasPendingClip)
        let loaded = store.loadPending()
        XCTAssertEqual(loaded?.samples16k, samples)
        XCTAssertEqual(loaded?.metadata.sampleCount, samples.count)

        store.clear()
        XCTAssertFalse(store.hasPendingClip)
        XCTAssertNil(store.loadPending())
    }

    func testCrashRecoveryStoreReplacesClipConsistently() {
        let dir = temporaryRecoveryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CrashRecoveryStore(directory: dir)

        store.save(samples16k: [0.1, 0.2], duration: 0.5, appName: "First")
        store.save(samples16k: [0.3, 0.4, 0.5], duration: 1.5, appName: "Second")

        let loaded = store.loadPending()
        XCTAssertEqual(loaded?.metadata.appName, "Second")
        XCTAssertEqual(loaded?.samples16k, [0.3, 0.4, 0.5])
        store.flush()

        let contents = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertEqual(Set(contents), Set(["pending.f32", "pending.json"]))
    }

    func testCrashRecoveryStoreLoadsAsynchronouslyOnMain() async {
        let dir = temporaryRecoveryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CrashRecoveryStore(directory: dir)
        let samples: [Float] = [0.5, 0.25]
        store.save(samples16k: samples, duration: 2.0, appName: "AsyncApp")

        let completed = expectation(description: "loaded")
        var loaded: CrashRecoveryStore.RecoveredClip?
        var wasMain = false
        store.loadPending { clip in
            loaded = clip
            wasMain = Thread.isMainThread
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 1)
        XCTAssertTrue(wasMain)
        XCTAssertEqual(loaded?.samples16k, samples)
        XCTAssertEqual(loaded?.metadata.appName, "AsyncApp")
    }

    func testCrashRecoveryStoreDiscardsInconsistentSampleCount() throws {
        let dir = temporaryRecoveryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CrashRecoveryStore(directory: dir)
        store.save(samples16k: [0.1, 0.2, 0.3], duration: 1.0, appName: "Bad")
        store.flush()

        let badMeta = CrashRecoveryStore.Metadata(
            duration: 1.0,
            appName: "Bad",
            createdAt: Date(),
            sampleCount: 99
        )
        let metaURL = dir.appendingPathComponent("pending.json")
        try JSONEncoder().encode(badMeta).write(to: metaURL, options: .atomic)

        XCTAssertNil(store.loadPending())
        XCTAssertFalse(store.hasPendingClip)
    }

    func testCrashRecoveryStoreIgnoresHalfPair() throws {
        let dir = temporaryRecoveryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CrashRecoveryStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0, 1, 2, 3]).write(to: dir.appendingPathComponent("pending.f32"))

        XCTAssertFalse(store.hasPendingClip)
        XCTAssertNil(store.loadPending())
    }

    // MARK: - TranscriptionEngine

    func testEffectiveChunkSecondsRespectsTightestLimit() {
        let both = TranscriptionEngine.ModelLimits(
            modelMaxAudioSeconds: 30,
            sessionMaxAudioSeconds: 20,
            supportsLongForm: false
        )
        let chunk = TranscriptionEngine.effectiveChunkSeconds(limits: both)
        XCTAssertGreaterThan(chunk, 0)
        XCTAssertLessThanOrEqual(chunk, 20)

        let modelTight = TranscriptionEngine.ModelLimits(
            modelMaxAudioSeconds: 12,
            sessionMaxAudioSeconds: 300,
            supportsLongForm: true
        )
        let modelChunk = TranscriptionEngine.effectiveChunkSeconds(limits: modelTight)
        XCTAssertGreaterThan(modelChunk, 0)
        XCTAssertLessThanOrEqual(modelChunk, 12)

        let unbounded = TranscriptionEngine.ModelLimits(
            modelMaxAudioSeconds: 0,
            sessionMaxAudioSeconds: 0,
            supportsLongForm: true
        )
        let defaultChunk = TranscriptionEngine.effectiveChunkSeconds(limits: unbounded)
        XCTAssertGreaterThan(defaultChunk, 0)
        XCTAssertLessThanOrEqual(defaultChunk, 60)
    }

    func testTranscribeHonorsPreCancelledFlag() async {
        let engine = TranscriptionEngine()
        let completed = expectation(description: "cancelled")
        engine.transcribe(
            [Float](repeating: 0.1, count: 16_000),
            shouldCancel: { true }
        ) { result in
            switch result {
            case .success:
                XCTFail("transcribe must not succeed when pre-cancelled")
            case .failure(let error):
                XCTAssertTrue(error is CancellationError)
            }
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 1)
    }

    func testTranscribeLongAudioHonorsPreCancelledFlag() async {
        let engine = TranscriptionEngine()
        let completed = expectation(description: "cancelled")
        engine.transcribeLongAudio(
            [Float](repeating: 0.1, count: 16_000),
            shouldCancel: { true }
        ) { result in
            switch result {
            case .success:
                XCTFail("long audio must not succeed when pre-cancelled")
            case .failure(let error):
                XCTAssertTrue(error is CancellationError)
            }
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 1)
    }

    func testTranscriptionEngineDeinitReleasesWithoutDeadlock() {
        var engine: TranscriptionEngine? = TranscriptionEngine()
        XCTAssertFalse(engine!.isReady)
        engine = nil
        XCTAssertNil(engine)
    }

    // MARK: - AudioRecorder / AudioClipRetention

    func testAudioRecorderStopWithoutActiveRecordingCompletesAsynchronouslyOnMain() async {
        let recorder = AudioRecorder()
        var completedSynchronously = false
        var didComplete = false
        let completed = expectation(description: "stop completed")

        recorder.stop { capture in
            didComplete = true
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(capture.samples16k.isEmpty)
            XCTAssertEqual(capture.durationSeconds, 0)
            completed.fulfill()
        }
        completedSynchronously = didComplete
        XCTAssertFalse(completedSynchronously)

        await fulfillment(of: [completed], timeout: 1)
        XCTAssertTrue(didComplete)
    }

    func testAudioRetentionClearCancelsPendingExpiryCallback() async {
        let retention = AudioClipRetention(retentionSeconds: 0.05, workQueue: .main)
        let unexpectedExpiry = expectation(description: "expiry must not fire after clear")
        unexpectedExpiry.isInverted = true
        var clearCount = 0
        retention.onClear = {
            clearCount += 1
            if clearCount > 1 {
                unexpectedExpiry.fulfill()
            }
        }

        retention.retain(LastAudioCapture(samples16k: [0.1], duration: 0.1, appName: "App"))
        retention.clear()
        XCTAssertEqual(clearCount, 1)

        await fulfillment(of: [unexpectedExpiry], timeout: 0.2)
        XCTAssertEqual(clearCount, 1)
    }
}
