import AVFoundation
import Foundation

enum AudioResamplerError: LocalizedError, Equatable {
    case converterUnavailable(sourceRate: Double, targetRate: Double)
    case invalidDuration(TimeInterval)
    case bufferAllocationFailed
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .converterUnavailable(let src, let dst):
            return "Unable to create audio converter (\(Int(src)) Hz → \(Int(dst)) Hz)"
        case .invalidDuration(let seconds):
            return "Invalid maximum audio duration: \(seconds)"
        case .bufferAllocationFailed:
            return "Unable to allocate audio resampling buffer"
        case .conversionFailed(let detail):
            return "Audio resampling failed: \(detail)"
        }
    }
}

/// Shared multichannel-to-mono downmixer and Float32 sample-rate converter.
/// Unlike the previous duplicated helpers, errors throw instead of silently
/// returning audio at the wrong sample rate.
enum AudioResampler {
    static let targetSampleRate: Double = 16_000

    static func downmixToMono(
        channels: UnsafePointer<UnsafeMutablePointer<Float>>,
        channelCount: Int,
        frameCount: Int,
        into output: inout [Float]
    ) {
        output.removeAll(keepingCapacity: true)
        guard channelCount > 0, frameCount > 0 else { return }
        if channelCount == 1 {
            output.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: frameCount))
            return
        }

        output.reserveCapacity(frameCount)
        let scale = 1.0 / Float(channelCount)
        for frame in 0..<frameCount {
            var sum: Float = 0
            for ch in 0..<channelCount {
                sum += channels[ch][frame]
            }
            output.append(sum * scale)
        }
    }

    static func downmixToMono(
        buffer: AVAudioPCMBuffer,
        into output: inout [Float]
    ) {
        guard let channels = buffer.floatChannelData else {
            output.removeAll(keepingCapacity: true)
            return
        }
        downmixToMono(
            channels: channels,
            channelCount: Int(buffer.format.channelCount),
            frameCount: Int(buffer.frameLength),
            into: &output
        )
    }

    static func rmsLevel(of samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { rmsLevel(of: $0) }
    }

    static func rmsLevel(of samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for value in samples { sum += value * value }
        let rms = sqrt(sum / Float(samples.count))
        let db = 20 * log10(max(rms, 1e-7))
        // Gate quiet-room floor (-45 dB) and reach full dynamic range across
        // normal conversational laptop mic levels (-45..-14 dB).
        let normalized = max(0, min(1, (db + 45) / 31))
        return pow(normalized, 1.15)
    }

    static func resample(
        _ input: [Float],
        from sourceRate: Double,
        to targetRate: Double = targetSampleRate
    ) throws -> [Float] {
        guard sourceRate.isFinite, targetRate.isFinite, sourceRate > 0, targetRate > 0 else {
            throw AudioResamplerError.converterUnavailable(sourceRate: sourceRate, targetRate: targetRate)
        }
        guard !input.isEmpty else { return [] }
        guard abs(sourceRate - targetRate) > 1 else { return input }
        guard input.count <= Int(AVAudioFrameCount.max) else {
            throw AudioResamplerError.bufferAllocationFailed
        }

        guard
            let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
            let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
            let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(input.count))
        else {
            throw AudioResamplerError.converterUnavailable(sourceRate: sourceRate, targetRate: targetRate)
        }

        sourceBuffer.frameLength = AVAudioFrameCount(input.count)
        input.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress {
                sourceBuffer.floatChannelData![0].update(from: base, count: input.count)
            }
        }

        let ratio = targetRate / sourceRate
        let capacityDouble = ceil(Double(input.count) * ratio) + 4096
        guard capacityDouble.isFinite, capacityDouble > 0, capacityDouble <= Double(AVAudioFrameCount.max) else {
            throw AudioResamplerError.bufferAllocationFailed
        }
        let capacity = AVAudioFrameCount(capacityDouble)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw AudioResamplerError.bufferAllocationFailed
        }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }

        if let error {
            throw AudioResamplerError.conversionFailed(error.localizedDescription)
        }
        if status == .error {
            throw AudioResamplerError.conversionFailed("converter returned error status")
        }

        let frames = Int(outputBuffer.frameLength)
        guard frames > 0, let channel = outputBuffer.floatChannelData?[0] else {
            throw AudioResamplerError.conversionFailed("converter produced empty output")
        }
        return Array(UnsafeBufferPointer(start: channel, count: frames))
    }
}

/// Incrementally downmixes and resamples hardware audio tap buffers to 16 kHz mono
/// Float32 PCM, avoiding a giant raw-rate recording buffer and stop-time copy.
final class StreamingAudioResampler {
    let sourceRate: Double
    let targetRate: Double
    let maxOutputSamples: Int

    private let sourceFormat: AVAudioFormat?
    private let targetFormat: AVAudioFormat?
    private let converter: AVAudioConverter?
    private let needsConversion: Bool

    private var monoScratch: [Float] = []
    private var outputSamples: [Float] = []
    private var reusableInputBuffer: AVAudioPCMBuffer?
    private var reusableOutputBuffer: AVAudioPCMBuffer?
    private(set) var inputFramesProcessed: Int = 0
    private(set) var conversionError: Error?

    init(sourceRate: Double, targetRate: Double = AudioResampler.targetSampleRate, maxDurationSeconds: TimeInterval) throws {
        guard sourceRate.isFinite, targetRate.isFinite, sourceRate > 0, targetRate > 0 else {
            throw AudioResamplerError.converterUnavailable(sourceRate: sourceRate, targetRate: targetRate)
        }
        guard maxDurationSeconds.isFinite, maxDurationSeconds > 0 else {
            throw AudioResamplerError.invalidDuration(maxDurationSeconds)
        }
        let maxSamplesDouble = targetRate * maxDurationSeconds
        guard maxSamplesDouble.isFinite, maxSamplesDouble >= 0, maxSamplesDouble <= Double(Int.max) else {
            throw AudioResamplerError.bufferAllocationFailed
        }
        self.sourceRate = sourceRate
        self.targetRate = targetRate
        self.maxOutputSamples = Int(maxSamplesDouble)
        self.needsConversion = abs(sourceRate - targetRate) > 1
        // Pre-allocate ~15s of target-rate PCM so short dictations avoid repeated
        // array doublings without reserving an unbounded buffer for huge durations.
        let preallocDouble = min(maxSamplesDouble, targetRate * 15)
        let prealloc = preallocDouble.isFinite && preallocDouble > 0
            ? Int(min(preallocDouble, Double(Int.max)))
            : 0
        self.outputSamples.reserveCapacity(min(prealloc, self.maxOutputSamples))

        if needsConversion {
            guard
                let srcFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
                let dstFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
                let conv = AVAudioConverter(from: srcFmt, to: dstFmt)
            else {
                throw AudioResamplerError.converterUnavailable(sourceRate: sourceRate, targetRate: targetRate)
            }
            self.sourceFormat = srcFmt
            self.targetFormat = dstFmt
            self.converter = conv
        } else {
            self.sourceFormat = nil
            self.targetFormat = nil
            self.converter = nil
        }
    }

    /// Processes one captured buffer and returns its normalized RMS level.
    @discardableResult
    func append(buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0, let channels = buffer.floatChannelData else { return 0 }
        let channelCount = Int(buffer.format.channelCount)
        guard channelCount > 0 else { return 0 }

        inputFramesProcessed += frameCount

        if channelCount == 1 {
            let ptr = UnsafeBufferPointer(start: channels[0], count: frameCount)
            let level = AudioResampler.rmsLevel(of: ptr)
            appendMonoSamples(ptr)
            return level
        }

        AudioResampler.downmixToMono(
            channels: channels,
            channelCount: channelCount,
            frameCount: frameCount,
            into: &monoScratch
        )
        let level = AudioResampler.rmsLevel(of: monoScratch)
        monoScratch.withUnsafeBufferPointer { appendMonoSamples($0) }
        return level
    }

    /// Test/utility entrypoint for feeding mono Float32 chunks directly.
    func append(monoChunk: [Float]) {
        guard !monoChunk.isEmpty else { return }
        inputFramesProcessed += monoChunk.count
        monoChunk.withUnsafeBufferPointer { appendMonoSamples($0) }
    }

    /// Returns the currently accumulated 16 kHz output and empties the internal
    /// buffer without flushing the converter. Intended for streaming consumers
    /// (`AudioFile.loadStreaming`) so output can be handed off incrementally.
    func drainAvailableSamples() -> [Float] {
        guard !outputSamples.isEmpty else { return [] }
        if conversionError != nil { return [] }
        var drained: [Float] = []
        swap(&drained, &outputSamples)
        return drained
    }

    /// Flushes any remaining samples buffered inside `AVAudioConverter` and returns the 16 kHz PCM.
    func finish() throws -> [Float] {
        if let conversionError {
            throw conversionError
        }

        if needsConversion, let converter, let targetFormat {
            let remaining = max(0, maxOutputSamples - outputSamples.count)
            if remaining > 0 {
                let tailCapacity = AVAudioFrameCount(min(remaining, 4096))
                let tailBuffer = ensureOutputBuffer(format: targetFormat, minCapacity: tailCapacity)
                if let tailBuffer {
                    tailBuffer.frameLength = 0
                    var error: NSError?
                    let status = converter.convert(to: tailBuffer, error: &error) { _, outStatus in
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    if let error {
                        throw AudioResamplerError.conversionFailed(error.localizedDescription)
                    }
                    if status == .error {
                        throw AudioResamplerError.conversionFailed("converter flush failed")
                    }
                    appendOutputBuffer(tailBuffer)
                }
            }
        }

        let result = outputSamples
        outputSamples.removeAll(keepingCapacity: false)
        monoScratch.removeAll(keepingCapacity: false)
        return result
    }

    func reset() {
        outputSamples.removeAll(keepingCapacity: false)
        monoScratch.removeAll(keepingCapacity: false)
        inputFramesProcessed = 0
        conversionError = nil
        converter?.reset()
    }

    private func appendMonoSamples(_ samples: UnsafeBufferPointer<Float>) {
        guard !samples.isEmpty, conversionError == nil else { return }
        let remaining = max(0, maxOutputSamples - outputSamples.count)
        guard remaining > 0 else { return }

        if !needsConversion {
            let count = min(samples.count, remaining)
            outputSamples.append(contentsOf: UnsafeBufferPointer(start: samples.baseAddress, count: count))
            return
        }

        guard let sourceFormat, let targetFormat, let converter, let base = samples.baseAddress else { return }
        let inFrames = AVAudioFrameCount(samples.count)
        guard let inBuffer = ensureInputBuffer(format: sourceFormat, minCapacity: inFrames) else {
            conversionError = AudioResamplerError.bufferAllocationFailed
            return
        }
        inBuffer.frameLength = inFrames
        inBuffer.floatChannelData![0].update(from: base, count: samples.count)

        let expectedOutDouble = ceil(Double(samples.count) * (targetRate / sourceRate)) + 128
        guard expectedOutDouble.isFinite,
              expectedOutDouble > 0,
              expectedOutDouble <= Double(AVAudioFrameCount.max) else {
            conversionError = AudioResamplerError.bufferAllocationFailed
            return
        }
        let expectedOut = AVAudioFrameCount(expectedOutDouble)
        guard let outBuffer = ensureOutputBuffer(format: targetFormat, minCapacity: expectedOut) else {
            conversionError = AudioResamplerError.bufferAllocationFailed
            return
        }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return inBuffer
        }

        if let error {
            conversionError = AudioResamplerError.conversionFailed(error.localizedDescription)
            return
        }
        if status == .error {
            conversionError = AudioResamplerError.conversionFailed("converter returned error status")
            return
        }

        appendOutputBuffer(outBuffer)
    }

    private func appendOutputBuffer(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channel = buffer.floatChannelData?[0] else { return }
        let remaining = max(0, maxOutputSamples - outputSamples.count)
        guard remaining > 0 else { return }
        let count = min(frames, remaining)
        outputSamples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
    }

    private func ensureInputBuffer(format: AVAudioFormat, minCapacity: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        if let existing = reusableInputBuffer, existing.frameCapacity >= minCapacity {
            return existing
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(minCapacity, 4096))
        reusableInputBuffer = buffer
        return buffer
    }

    private func ensureOutputBuffer(format: AVAudioFormat, minCapacity: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        if let existing = reusableOutputBuffer, existing.frameCapacity >= minCapacity {
            return existing
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(minCapacity, 2048))
        reusableOutputBuffer = buffer
        return buffer
    }
}
