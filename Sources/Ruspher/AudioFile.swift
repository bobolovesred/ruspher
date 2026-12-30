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

    /// Streams the file in fixed-size chunks through `StreamingAudioResampler`
    /// so large files never allocate a giant full-file PCM buffer or overflow `AVAudioFrameCount`.
    static func load(
        url: URL,
        maxDurationSeconds: TimeInterval = maxFileDurationSeconds,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let sourceFormat = file.processingFormat
        let sampleRate = sourceFormat.sampleRate

        if sampleRate > 0, file.length > 0 {
            let estimatedDuration = Double(file.length) / sampleRate
            if estimatedDuration > maxDurationSeconds {
                throw AudioFileError.durationExceeded(maxMinutes: max(1, Int(maxDurationSeconds / 60)))
            }
        }

        let resampler = try StreamingAudioResampler(
            sourceRate: sampleRate,
            targetRate: AudioResampler.targetSampleRate,
            maxDurationSeconds: maxDurationSeconds
        )

        guard let chunkBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: readChunkFrames) else {
            throw AudioFileError.bufferAllocationFailed
        }

        let maxFrames = Int64(ceil(sampleRate * maxDurationSeconds))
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
                // AVAudioFile throws eofErr (-39) on some formats when reaching EOF.
                let nsError = error as NSError
                if totalFramesRead > 0 && (
                    file.framePosition >= file.length ||
                    (nsError.domain == NSOSStatusErrorDomain && nsError.code == -39)
                ) {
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
                throw AudioFileError.durationExceeded(maxMinutes: max(1, Int(maxDurationSeconds / 60)))
            }

            resampler.append(buffer: chunkBuffer)
        }

        return try resampler.finish()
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
        let maxSamples = max(1, Int(sampleRate * maxChunkSeconds))
        guard samples.count > maxSamples else {
            return samples.isEmpty ? [] : [samples[...]]
        }

        let windowSize = max(1, Int(sampleRate * 0.2))
        let searchLength = min(maxSamples / 2, Int(sampleRate * searchTailSeconds))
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
                pos += windowSize / 2
            }

            chunks.append(samples[start..<bestSplit])
            start = bestSplit
        }

        return chunks
    }
}
