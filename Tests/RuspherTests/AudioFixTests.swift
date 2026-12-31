import AVFoundation
import Foundation
import XCTest
@testable import Ruspher

final class AudioFixTests: XCTestCase {
    private enum TestFailure: Error {
        case stop
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-audiofix-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func writeWAV(
        to url: URL,
        sampleRate: Double = 48_000,
        channels: AVAudioChannelCount = 2,
        frames: AVAudioFrameCount
    ) throws -> URL {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        guard frames > 0 else { return url }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let sample = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / sampleRate) * 0.25)
            for ch in 0..<Int(channels) {
                buffer.floatChannelData![ch][i] = sample
            }
        }
        try file.write(from: buffer)
        return url
    }

    // MARK: - AudioResampler edge cases

    func testAudioResamplerEmptyInputAndInvalidRates() throws {
        XCTAssertEqual(try AudioResampler.resample([], from: 48_000, to: 16_000), [])
        XCTAssertEqual(try AudioResampler.resample([], from: 16_000, to: 16_000), [])

        XCTAssertThrowsError(try AudioResampler.resample([], from: 0, to: 16_000))
        XCTAssertThrowsError(try AudioResampler.resample([], from: 16_000, to: 0))
        XCTAssertThrowsError(try AudioResampler.resample([0.1], from: -48_000, to: 16_000))
        XCTAssertThrowsError(try AudioResampler.resample([0.1], from: Double.nan, to: 16_000))
    }

    func testStreamingAudioResamplerRejectsInvalidConfiguration() {
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: 0, maxDurationSeconds: 10))
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: 48_000, targetRate: 0, maxDurationSeconds: 10))
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: 48_000, maxDurationSeconds: 0))
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: 48_000, maxDurationSeconds: -1))
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: 48_000, maxDurationSeconds: .nan))
        XCTAssertThrowsError(try StreamingAudioResampler(sourceRate: .infinity, maxDurationSeconds: 10))
    }

    func testStreamingAudioResamplerEmptyFinishAndDrain() throws {
        let emptyStream = try StreamingAudioResampler(sourceRate: 48_000, targetRate: 16_000, maxDurationSeconds: 10)
        emptyStream.append(monoChunk: [])
        XCTAssertEqual(emptyStream.drainAvailableSamples(), [])
        XCTAssertEqual(try emptyStream.finish(), [])

        let stream = try StreamingAudioResampler(sourceRate: 48_000, targetRate: 16_000, maxDurationSeconds: 10)
        stream.append(monoChunk: [Float](repeating: 0.25, count: 4_800))
        let drained = stream.drainAvailableSamples()
        XCTAssertGreaterThan(drained.count, 0)
        XCTAssertTrue(stream.drainAvailableSamples().isEmpty)
        let tail = try stream.finish()
        let expected = 1_600
        XCTAssertGreaterThan(drained.count + tail.count, expected - 128)
        XCTAssertLessThan(drained.count + tail.count, expected + 128)
    }

    func testStreamingAudioResamplerCapsAtMaxDuration() throws {
        // 0.1 s at 16 kHz -> at most 1600 output samples.
        let stream = try StreamingAudioResampler(sourceRate: 48_000, targetRate: 16_000, maxDurationSeconds: 0.1)
        let chunk = [Float](repeating: 0.25, count: 4_800)
        for _ in 0..<4 {
            stream.append(monoChunk: chunk)
        }
        let output = try stream.finish()
        XCTAssertLessThanOrEqual(output.count, 1_600)
        XCTAssertGreaterThan(output.count, 1_400)
    }

    // MARK: - AudioFile streaming

    func testAudioFileLoadStreamingDeliversSameSamplesAsLoad() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try writeWAV(
            to: dir.appendingPathComponent("stereo48k.wav"),
            sampleRate: 48_000,
            channels: 2,
            frames: AVAudioFrameCount(48_000 * 2)
        )

        let loaded = try AudioFile.load(url: url)
        var streamed: [Float] = []
        var chunkCount = 0
        let total = try AudioFile.loadStreaming(url: url) { chunk in
            XCTAssertFalse(chunk.isEmpty)
            chunkCount += 1
            streamed.append(contentsOf: chunk)
        }

        XCTAssertGreaterThan(chunkCount, 1)
        XCTAssertEqual(total, streamed.count)
        XCTAssertEqual(streamed.count, loaded.count)
        XCTAssertEqual(streamed, loaded)
        XCTAssertEqual(Double(streamed.count), 32_000.0, accuracy: 250.0)
    }

    func testAudioFileLoadStreamingRespectsCancellationAndPropagatesCallbackErrors() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try writeWAV(
            to: dir.appendingPathComponent("stereo48k.wav"),
            sampleRate: 48_000,
            channels: 2,
            frames: AVAudioFrameCount(48_000 * 2)
        )

        let flag = CancellationFlag()
        flag.cancel()
        XCTAssertThrowsError(try AudioFile.loadStreaming(url: url, shouldCancel: { flag.isCancelled }, onSamples: { _ in })) { error in
            XCTAssertTrue(error is CancellationError)
        }

        var cancelledDuringStream = false
        XCTAssertThrowsError(try AudioFile.loadStreaming(
            url: url,
            shouldCancel: { cancelledDuringStream },
            onSamples: { _ in cancelledDuringStream = true }
        )) { error in
            XCTAssertTrue(error is CancellationError)
        }

        var callbacks = 0
        XCTAssertThrowsError(try AudioFile.loadStreaming(url: url, onSamples: { _ in
            callbacks += 1
            throw TestFailure.stop
        })) { error in
            XCTAssertTrue(error is TestFailure)
        }
        XCTAssertEqual(callbacks, 1)
    }

    func testAudioFileRespectsDurationLimitAndHandlesEmptyFile() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try writeWAV(
            to: dir.appendingPathComponent("one-second.wav"),
            sampleRate: 48_000,
            channels: 2,
            frames: AVAudioFrameCount(48_000)
        )

        XCTAssertThrowsError(try AudioFile.load(url: url, maxDurationSeconds: 0.5)) { error in
            guard case AudioFile.AudioFileError.durationExceeded = error else {
                return XCTFail("Expected durationExceeded, got \(error)")
            }
        }
        XCTAssertThrowsError(try AudioFile.loadStreaming(url: url, maxDurationSeconds: 0.5, onSamples: { _ in })) { error in
            guard case AudioFile.AudioFileError.durationExceeded = error else {
                return XCTFail("Expected durationExceeded, got \(error)")
            }
        }
        XCTAssertThrowsError(try AudioFile.load(url: url, maxDurationSeconds: 0)) { error in
            XCTAssertTrue(error is AudioResamplerError)
        }

        let emptyURL = try writeWAV(
            to: dir.appendingPathComponent("empty.wav"),
            sampleRate: 48_000,
            channels: 2,
            frames: 0
        )
        XCTAssertEqual(try AudioFile.load(url: emptyURL), [])
        var delivered = 0
        let total = try AudioFile.loadStreaming(url: emptyURL) { chunk in
            delivered += chunk.count
        }
        XCTAssertEqual(total, 0)
        XCTAssertEqual(delivered, 0)
    }

    // MARK: - splitIntoChunks edge cases

    func testAudioFileSplitIntoChunksHandlesEmptyShortAndDegenerateInputs() {
        XCTAssertTrue(AudioFile.splitIntoChunks([]).isEmpty)

        let short: [Float] = [0.1, 0.2, 0.3]
        let shortChunks = AudioFile.splitIntoChunks(short, sampleRate: 16_000, maxChunkSeconds: 60)
        XCTAssertEqual(shortChunks.count, 1)
        XCTAssertEqual(Array(shortChunks[0]), short)

        // Tiny sample rate / window sizes must still make forward progress and
        // never exceed the configured chunk size.
        let sampleRate = 1_000.0
        let maxChunkSeconds = 0.5
        let maxSamples = Int(sampleRate * maxChunkSeconds)
        let input = (0..<10_000).map { Float($0 % 97) / 100.0 }
        let chunks = AudioFile.splitIntoChunks(
            input,
            sampleRate: sampleRate,
            maxChunkSeconds: maxChunkSeconds,
            searchTailSeconds: 0.2
        )
        XCTAssertGreaterThan(chunks.count, 1)
        var reconstructed: [Float] = []
        for chunk in chunks {
            XCTAssertFalse(chunk.isEmpty)
            XCTAssertLessThanOrEqual(chunk.count, maxSamples)
            reconstructed.append(contentsOf: chunk)
        }
        XCTAssertEqual(reconstructed, input)

        // Degenerate maxChunkSeconds still terminates and covers all samples.
        let tinyChunks = AudioFile.splitIntoChunks(
            Array(input.prefix(25)),
            sampleRate: sampleRate,
            maxChunkSeconds: 0,
            searchTailSeconds: -1
        )
        XCTAssertEqual(tinyChunks.reduce(0) { $0 + $1.count }, 25)
        XCTAssertTrue(tinyChunks.allSatisfy { $0.count == 1 })
    }

    // MARK: - AudioClipRetention

    func testAudioRetentionStaleTimerDoesNotClearReplacementCapture() async {
        let queue = DispatchQueue(label: "test.retention.stale")
        let retention = AudioClipRetention(retentionSeconds: 0.05, workQueue: queue)
        var clearCount = 0
        retention.onClear = { clearCount += 1 }

        retention.retain(
            LastAudioCapture(samples16k: [0.1], duration: 0.1, appName: "First"),
            after: 0.05
        )
        retention.retain(
            LastAudioCapture(samples16k: [0.2], duration: 0.2, appName: "Second"),
            after: 5
        )

        try? await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertEqual(clearCount, 0)
        XCTAssertTrue(retention.hasCapture)
        XCTAssertEqual(retention.capture?.appName, "Second")
        retention.clear()
        XCTAssertEqual(clearCount, 1)
    }

    func testAudioRetentionStaleTimerAfterClearDoesNotClearNewCapture() async {
        let queue = DispatchQueue(label: "test.retention.clear")
        let retention = AudioClipRetention(retentionSeconds: 0.05, workQueue: queue)
        var clearCount = 0
        retention.onClear = { clearCount += 1 }

        retention.retain(
            LastAudioCapture(samples16k: [0.1], duration: 0.1, appName: "First"),
            after: 0.05
        )
        retention.clear()
        XCTAssertEqual(clearCount, 1)
        retention.retain(
            LastAudioCapture(samples16k: [0.3], duration: 0.3, appName: "Third"),
            after: 5
        )

        try? await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertEqual(clearCount, 1)
        XCTAssertEqual(retention.capture?.appName, "Third")
        retention.clear()
        XCTAssertEqual(clearCount, 2)
    }

    func testAudioRetentionConcurrentRetainClearAndHasCapture() {
        let retention = AudioClipRetention(retentionSeconds: 60, workQueue: DispatchQueue(label: "test.retention.concurrent"))
        let capture = LastAudioCapture(samples16k: [0.1, 0.2], duration: 0.5, appName: "App")
        let group = DispatchGroup()

        for worker in 0..<8 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                for i in 0..<250 {
                    switch (worker + i) % 5 {
                    case 0:
                        retention.retain(capture, after: 60)
                    case 1:
                        _ = retention.clear()
                    case 2:
                        _ = retention.hasCapture
                    case 3:
                        _ = retention.capture
                    default:
                        retention.onClear = {}
                    }
                }
                group.leave()
            }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        retention.retain(capture, after: 60)
        XCTAssertTrue(retention.hasCapture)
        retention.clear()
        XCTAssertFalse(retention.hasCapture)
    }

    // MARK: - AudioDucker

    func testAudioDuckerVolumeHelpers() {
        XCTAssertNil(AudioDucker.duckedVolume(for: 0.08))
        XCTAssertNil(AudioDucker.duckedVolume(for: 0))
        XCTAssertNil(AudioDucker.duckedVolume(for: -0.5))
        XCTAssertNil(AudioDucker.duckedVolume(for: .nan))

        XCTAssertEqual(AudioDucker.duckedVolume(for: 0.5), 0.1)
        XCTAssertEqual(AudioDucker.duckedVolume(for: 1.0), 0.12)

        XCTAssertEqual(
            AudioDucker.restoredVolume(original: 0.7, current: 0.1, ducked: 0.1),
            0.7
        )
        XCTAssertEqual(
            AudioDucker.restoredVolume(original: 0.7, current: 0.12, ducked: 0.1),
            0.7
        )
        XCTAssertNil(AudioDucker.restoredVolume(original: 0.7, current: 0.5, ducked: 0.1))
        XCTAssertNil(AudioDucker.restoredVolume(original: 0.7, current: .nan, ducked: 0.1))
        XCTAssertEqual(
            AudioDucker.restoredVolume(original: 1.5, current: 0.1, ducked: 0.1),
            1.0
        )
        XCTAssertEqual(
            AudioDucker.restoredVolume(original: -0.2, current: 0.1, ducked: 0.1),
            0.0
        )
    }

    func testAudioDuckerRestoreSyncDoesNotDeadlockOnOwnQueue() {
        let ducker = AudioDucker()
        let finished = expectation(description: "restoreSync returned")
        ducker.queue.async {
            ducker.restoreSync()
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2.0)
    }

    func testAudioDuckerRestoreSyncFromCallerQueue() {
        let ducker = AudioDucker()
        ducker.restoreSync()
    }
}
