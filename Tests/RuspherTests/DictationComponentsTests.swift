import Foundation
import XCTest
@testable import Ruspher

private enum FakeError: Error, Equatable {
    case boom
}

final class DictationComponentsTests: XCTestCase {
    // MARK: - TextTransformRunner

    func testRunnerSuccessInvokesOnlyOnSuccess() async {
        let runner = TextTransformRunner()
        let success = expectation(description: "success")
        var received: String?
        var otherCallbackFired = false

        runner.run(
            logPrefix: "test",
            operation: { "result" },
            onSuccess: { value in
                received = value
                success.fulfill()
            },
            onCancellation: { otherCallbackFired = true },
            onFailure: { _ in otherCallbackFired = true }
        )

        await fulfillment(of: [success], timeout: 1)
        XCTAssertEqual(received, "result")
        XCTAssertFalse(otherCallbackFired)
        XCTAssertFalse(runner.hasActiveTask)
    }

    func testRunnerCancellationErrorInvokesOnCancellation() async {
        let runner = TextTransformRunner()
        let cancelled = expectation(description: "cancelled")
        var otherCallbackFired = false

        runner.run(
            logPrefix: "test",
            operation: { throw CancellationError() },
            onSuccess: { _ in otherCallbackFired = true },
            onCancellation: { cancelled.fulfill() },
            onFailure: { _ in otherCallbackFired = true }
        )

        await fulfillment(of: [cancelled], timeout: 1)
        XCTAssertFalse(otherCallbackFired)
        XCTAssertFalse(runner.hasActiveTask)
    }

    func testRunnerFailurePassesErrorToOnFailure() async {
        let runner = TextTransformRunner()
        let failed = expectation(description: "failed")
        var receivedError: Error?
        var otherCallbackFired = false

        runner.run(
            logPrefix: "test",
            operation: { throw FakeError.boom },
            onSuccess: { _ in otherCallbackFired = true },
            onCancellation: { otherCallbackFired = true },
            onFailure: { error in
                receivedError = error
                failed.fulfill()
            }
        )

        await fulfillment(of: [failed], timeout: 1)
        XCTAssertEqual(receivedError as? FakeError, .boom)
        XCTAssertFalse(otherCallbackFired)
        XCTAssertFalse(runner.hasActiveTask)
    }

    func testRunnerNewRunSupersedesPreviousWithoutCallbacksFromOldRun() async {
        let runner = TextTransformRunner()
        let newSuccess = expectation(description: "new success")
        var received: String?
        var oldCallbackFired = false

        runner.run(
            logPrefix: "old",
            operation: {
                try await Task.sleep(nanoseconds: 100_000_000)
                return "old"
            },
            onSuccess: { _ in oldCallbackFired = true },
            onCancellation: { oldCallbackFired = true },
            onFailure: { _ in oldCallbackFired = true }
        )

        runner.run(
            logPrefix: "new",
            operation: { "new" },
            onSuccess: { value in
                received = value
                newSuccess.fulfill()
            },
            onCancellation: {},
            onFailure: { _ in XCTFail("new run must not fail") }
        )

        await fulfillment(of: [newSuccess], timeout: 1)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(received, "new")
        XCTAssertFalse(oldCallbackFired)
    }

    func testRunnerCancelSuppressesCallbacksAndClearsActiveFlag() async {
        let runner = TextTransformRunner()
        var callbackFired = false

        runner.run(
            logPrefix: "cancel",
            operation: {
                try await Task.sleep(nanoseconds: 300_000_000)
                return "late"
            },
            onSuccess: { _ in callbackFired = true },
            onCancellation: { callbackFired = true },
            onFailure: { _ in callbackFired = true }
        )

        XCTAssertTrue(runner.hasActiveTask)
        runner.cancel()
        XCTAssertFalse(runner.hasActiveTask)

        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertFalse(callbackFired)
    }

    // MARK: - AudioClipRetention

    func testAudioRetentionRetainAndClear() {
        let retention = AudioClipRetention()
        var clearCount = 0
        retention.onClear = { clearCount += 1 }

        XCTAssertFalse(retention.hasCapture)
        retention.clear()
        XCTAssertEqual(clearCount, 0)

        let capture = LastAudioCapture(samples16k: [0.1, 0.2], duration: 1.5, appName: "App")
        retention.retain(capture, after: 60)
        XCTAssertTrue(retention.hasCapture)
        XCTAssertEqual(retention.capture?.duration, 1.5)

        retention.clear()
        XCTAssertFalse(retention.hasCapture)
        XCTAssertEqual(clearCount, 1)
    }

    func testAudioRetentionExpiresAndNotifies() async {
        let retention = AudioClipRetention(retentionSeconds: 0.05, workQueue: .main)
        let expired = expectation(description: "expired")
        retention.onClear = { expired.fulfill() }

        retention.retain(LastAudioCapture(samples16k: [0.1], duration: 0.1, appName: "App"))
        await fulfillment(of: [expired], timeout: 1)
        XCTAssertFalse(retention.hasCapture)
    }

    func testAudioRetentionReplacesPreviousExpiry() async {
        let retention = AudioClipRetention(retentionSeconds: 0.05, workQueue: .main)
        let expired = expectation(description: "expired")
        expired.isInverted = true
        retention.onClear = { expired.fulfill() }

        retention.retain(LastAudioCapture(samples16k: [0.1], duration: 0.1, appName: "First"), after: 0.05)
        retention.retain(LastAudioCapture(samples16k: [0.2], duration: 0.2, appName: "Second"), after: 5)

        await fulfillment(of: [expired], timeout: 0.2)
        XCTAssertEqual(retention.capture?.appName, "Second")
        retention.clear()
    }

    func testAudioRetentionMemoryPressureInstallIsIdempotent() {
        let retention = AudioClipRetention()
        retention.installMemoryPressureHandler()
        retention.installMemoryPressureHandler()
        XCTAssertFalse(retention.hasCapture)
    }

    // MARK: - RecordingSession

    func testRecordingSessionDefaults() {
        let started = Date()
        let session = RecordingSession(
            startedAt: started,
            appName: "Editor",
            bundleID: "com.example.editor",
            translateMode: false,
            commandMode: true,
            selectedText: "selected"
        )

        XCTAssertFalse(session.translateMode)
        XCTAssertTrue(session.commandMode)
        XCTAssertEqual(session.selectedText, "selected")
        XCTAssertFalse(session.heardVoice)
        XCTAssertFalse(session.hitRecordingLimit)
    }
}
