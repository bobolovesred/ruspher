import AVFoundation
import Foundation

/// Loads any audio file macOS can decode into 16 kHz mono Float32 PCM using
/// bounded chunked reads, and provides silence-aware chunking for long files.
enum AudioFile {
    static let maxFileDurationSeconds: TimeInterval = 4 * 60 * 60 // 4 hours safety cap
    static let readChunkFrames: AVAudioFrameCount = 65_536

    enum AudioFileError: LocalizedError {
        case bufferAllocationFailed
        case durationExceeded(maxMinutes: Int)

        var errorDescription: String? {
            switch self {
            case .bufferAllocationFailed:
                return L10n.tr("model.error.audio_read")
            case .durationExceeded(let maxMinutes):
                return L10n.tr("overlay.limit_reached", maxMinutes)
            }
        }
    }

    /// Loads the file into a single 16 kHz mono PCM array. Kept for callers
    /// that need the full buffer, but built on top of `loadStreaming` so only
    /// bounded chunk buffers live inside the resampler.
    static func load(
        url: URL,
        maxDurationSeconds: TimeInterval = maxFileDurationSeconds,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> [Float] {
        if shouldCancel?() == true { throw CancellationError() }
        guard maxDurationSeconds.isFinite, maxDurationSeconds > 0 else {
            throw AudioResamplerError.invalidDuration(maxDurationSeconds)
        }
        let file = try AVAudioFile(forReading: url)
        let sampleRate = file.processingFormat.sampleRate

        var result: [Float] = []
        if sampleRate.isFinite, sampleRate > 0, file.length > 0 {
            let estimatedOutput = Double(file.length) / sampleRate * AudioResampler.targetSampleRate
            let maxOutput = AudioResampler.targetSampleRate * maxDurationSeconds
            if estimatedOutput.isFinite, estimatedOutput > 0, estimatedOutput <= maxOutput {
                let capacity = min(estimatedOutput, Double(Int.max - 1024))
                result.reserveCapacity(Int(capacity) + 1024)
            }
        }

        try stream(
            file: file,
            sampleRate: sampleRate,
            maxDurationSeconds: maxDurationSeconds,
            shouldCancel: shouldCancel
        ) { chunk in
            result.append(contentsOf: chunk)
        }
        return result
    }

    /// Decodes, downmixes and resamples `url` in bounded chunks, delivering
    /// 16 kHz mono Float32 PCM to `onSamples` incrementally. Callers that
    /// hand chunks directly to long-form transcription avoid materializing the
    /// entire recording in memory (a 4-hour file would otherwise be ~0.9 GB).
    /// Returns the total number of target-rate samples delivered.
    @discardableResult
    static func loadStreaming(
        url: URL,
        maxDurationSeconds: TimeInterval = maxFileDurationSeconds,
        shouldCancel: (() -> Bool)? = nil,
        onSamples: ([Float]) throws -> Void
    ) throws -> Int {
        if shouldCancel?() == true { throw CancellationError() }
        guard maxDurationSeconds.isFinite, maxDurationSeconds > 0 else {
            throw AudioResamplerError.invalidDuration(maxDurationSeconds)
        }
        let file = try AVAudioFile(forReading: url)
        let sampleRate = file.processingFormat.sampleRate
        var totalOutputSamples = 0
        try stream(
            file: file,
            sampleRate: sampleRate,
            maxDurationSeconds: maxDurationSeconds,
            shouldCancel: shouldCancel
        ) { chunk in
            try onSamples(chunk)
            totalOutputSamples += chunk.count
        }
        return totalOutputSamples
    }

    private static func stream(
        file: AVAudioFile,
        sampleRate: Double,
        maxDurationSeconds: TimeInterval,
        shouldCancel: (() -> Bool)?,
        onSamples: ([Float]) throws -> Void
    ) throws {
        let minutesDouble = maxDurationSeconds / 60
        let maxMinutes = minutesDouble.isFinite && minutesDouble >= 1
            ? Int(min(minutesDouble, Double(Int.max)))
            : 1

        if sampleRate.isFinite, sampleRate > 0, file.length > 0 {
            let estimatedDuration = Double(file.length) / sampleRate
            if estimatedDuration > maxDurationSeconds {
                throw AudioFileError.durationExceeded(maxMinutes: maxMinutes)
            }
        }

        let resampler = try StreamingAudioResampler(
            sourceRate: sampleRate,
            targetRate: AudioResampler.targetSampleRate,
            maxDurationSeconds: maxDurationSeconds
        )

        guard let chunkBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: readChunkFrames) else {
            throw AudioFileError.bufferAllocationFailed
        }

        let maxFrames: Int64
        let maxFramesDouble = ceil(sampleRate * maxDurationSeconds)
        if !maxFramesDouble.isFinite || maxFramesDouble >= Double(Int64.max) {
            maxFrames = Int64.max
        } else if maxFramesDouble <= 0 {
            maxFrames = 0
        } else {
            maxFrames = Int64(maxFramesDouble)
        }

        var totalFramesRead: Int64 = 0

        while true {
            if shouldCancel?() == true {
                throw CancellationError()
            }

            let toRead: AVAudioFrameCount
            if file.length > 0 {
                let remaining = file.length - file.framePosition
                if remaining <= 0 {
                    break
                }
                toRead = AVAudioFrameCount(min(Int64(readChunkFrames), remaining))
            } else {
                toRead = readChunkFrames
            }

            chunkBuffer.frameLength = 0
            do {
                try file.read(into: chunkBuffer, frameCount: toRead)
            } catch {
                // AVAudioFile throws eofErr (-39) on some formats when reaching
                // EOF (including zero-frame files); treat it as end of stream.
                let nsError = error as NSError
                let isEOF = nsError.domain == NSOSStatusErrorDomain && nsError.code == -39
                let reachedEnd = file.length > 0 && file.framePosition >= file.length
                if isEOF || reachedEnd {
                    break
                }
                throw error
            }

            let frames = Int64(chunkBuffer.frameLength)
            if frames == 0 {
                break
            }

            totalFramesRead += frames
            if maxFrames > 0, totalFramesRead > maxFrames {
                throw AudioFileError.durationExceeded(maxMinutes: maxMinutes)
            }

            if shouldCancel?() == true {
                throw CancellationError()
            }

            resampler.append(buffer: chunkBuffer)
            if let conversionError = resampler.conversionError {
                throw conversionError
            }

            if shouldCancel?() == true {
                throw CancellationError()
            }

            let available = resampler.drainAvailableSamples()
            if !available.isEmpty {
                try onSamples(available)
            }
        }

        if shouldCancel?() == true {
            throw CancellationError()
        }

        let tail = try resampler.finish()
        if !tail.isEmpty {
            if shouldCancel?() == true {
                throw CancellationError()
            }
            try onSamples(tail)
        }
    }

    static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double) throws -> [Float] {
        try AudioResampler.resample(input, from: sourceRate, to: targetRate)
    }

    /// Splits long 16 kHz mono PCM into chunks of at most `maxChunkSeconds`,
    /// preferring the quietest 200 ms window inside the trailing search region
    /// so words are not clipped across boundaries.
    static func splitIntoChunks(
        _ samples: [Float],
        sampleRate: Double = AudioResampler.targetSampleRate,
        maxChunkSeconds: Double = 60,
        searchTailSeconds: Double = 10
    ) -> [ArraySlice<Float>] {
        guard !samples.isEmpty else { return [] }

        let safeRate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 0
        let maxSamplesDouble = safeRate * maxChunkSeconds
        let maxSamples: Int
        if !maxSamplesDouble.isFinite || maxSamplesDouble <= 0 {
            maxSamples = 1
        } else {
            maxSamples = max(1, Int(min(maxSamplesDouble, Double(Int.max))))
        }
        guard samples.count > maxSamples else {
            return [samples[...]]
        }

        let windowDouble = safeRate * 0.2
        let windowSize = max(1, windowDouble.isFinite && windowDouble > 0
            ? Int(min(windowDouble, Double(Int.max)))
            : 1)
        let safeSearchTail = searchTailSeconds.isFinite && searchTailSeconds > 0 ? searchTailSeconds : 0
        let searchDouble = safeRate * safeSearchTail
        let searchSamples = searchDouble.isFinite && searchDouble > 0
            ? Int(min(searchDouble, Double(Int.max)))
            : 0
        let searchLength = max(0, min(maxSamples / 2, searchSamples))
        var chunks: [ArraySlice<Float>] = []
        var start = 0

        while start < samples.count {
            let remaining = samples.count - start
            if remaining <= maxSamples {
                chunks.append(samples[start..<samples.count])
                break
            }

            let hardEnd = start + maxSamples
            let searchStart = max(start + windowSize, hardEnd - searchLength)
            var bestSplit = hardEnd
            var lowestEnergy: Float = .greatestFiniteMagnitude

            var pos = searchStart
            while pos + windowSize <= hardEnd {
                var energy: Float = 0
                for i in pos..<(pos + windowSize) {
                    let s = samples[i]
                    energy += s * s
                }
                if energy < lowestEnergy {
                    lowestEnergy = energy
                    bestSplit = pos + windowSize / 2
                }
                pos += max(1, windowSize / 2)
            }

            // Guarantee forward progress and never exceed the chunk limit.
            let split = max(start + 1, min(hardEnd, bestSplit))
            chunks.append(samples[start..<split])
            start = split
        }

        return chunks
    }
}
