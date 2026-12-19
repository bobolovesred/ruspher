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
        var samples: [Float] = []
        AudioResampler.downmixToMono(buffer: sourceBuffer, into: &samples)
        return try AudioResampler.resample(samples, from: sourceFormat.sampleRate, to: AudioResampler.targetSampleRate)
    }

    static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double) throws -> [Float] {
        try AudioResampler.resample(input, from: sourceRate, to: targetRate)
    }
}
