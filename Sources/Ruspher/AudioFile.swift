import AVFoundation

/// Loads any audio file macOS can decode and returns 16 kHz mono Float32 PCM.
enum AudioFile {
    static func load(url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let sourceFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)

        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frameCount) else {
            throw NSError(domain: "Ruspher", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("model.error.audio_read")
            ])
        }

        try file.read(into: sourceBuffer)
        guard let channel = sourceBuffer.floatChannelData?[0] else { return [] }

        var samples = Array(UnsafeBufferPointer(start: channel, count: Int(sourceBuffer.frameLength)))

        if sourceFormat.channelCount > 1, let channels = sourceBuffer.floatChannelData {
            let frames = Int(sourceBuffer.frameLength)
            let count = Int(sourceFormat.channelCount)
            var mono = [Float](repeating: 0, count: frames)
            for frame in 0..<frames {
                var sum: Float = 0
                for ch in 0..<count { sum += channels[ch][frame] }
                mono[frame] = sum / Float(count)
            }
            samples = mono
        }

        return resample(samples, from: sourceFormat.sampleRate, to: 16_000)
    }

    static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !input.isEmpty else { return [] }
        guard abs(sourceRate - targetRate) > 1 else { return input }

        guard
            let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
            let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
            let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(input.count))
        else {
            return input
        }

        sourceBuffer.frameLength = AVAudioFrameCount(input.count)
        input.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress {
                sourceBuffer.floatChannelData![0].update(from: base, count: input.count)
            }
        }

        let capacity = AVAudioFrameCount(Double(input.count) * (targetRate / sourceRate) + 4096)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return input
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
            print("Ruspher: resample error: \(error)")
            return input
        }
        if status == .error || outputBuffer.frameLength == 0 {
            return input
        }

        let frames = Int(outputBuffer.frameLength)
        guard let channel = outputBuffer.floatChannelData?[0] else { return input }
        return Array(UnsafeBufferPointer(start: channel, count: frames))
    }
}
