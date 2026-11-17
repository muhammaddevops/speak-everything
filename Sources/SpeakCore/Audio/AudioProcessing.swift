import AVFoundation
import Foundation

public enum AudioProcessing {
    public static let sampleRate: Double = 16_000

    /// Root-mean-square level of a chunk of samples.
    public static func rms<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Converts an RMS value to a 0…1 meter value tuned for speech (‑55 dBFS → 0, ‑10 dBFS → 1).
    public static func meterLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return max(0, min(1, (db + 55) / 45))
    }

    public struct SpeechAnalysis: Equatable {
        public var hasSpeech: Bool
        /// Range of samples that contain speech, padded on both sides.
        public var speechRange: Range<Int>
    }

    /// Simple energy-based voice activity detection with an adaptive noise floor.
    /// Used to skip silent recordings (which make Whisper hallucinate) and to trim silence.
    public static func analyzeSpeech(_ samples: [Float],
                                     frameMs: Int = 30,
                                     paddingMs: Int = 400,
                                     minSpeechMs: Int = 150) -> SpeechAnalysis {
        let frame = Int(sampleRate) * frameMs / 1000
        guard samples.count >= frame else {
            return SpeechAnalysis(hasSpeech: false, speechRange: 0..<samples.count)
        }
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / frame + 1)
        var i = 0
        while i + frame <= samples.count {
            levels.append(rms(samples[i..<(i + frame)]))
            i += frame
        }
        let sorted = levels.sorted()
        let noiseFloor = sorted[sorted.count / 10]
        // About -42 dBFS absolute minimum, or 3.5x the background noise.
        let threshold = max(0.008, noiseFloor * 3.5)

        var first: Int?
        var last: Int?
        var speechFrames = 0
        for (index, level) in levels.enumerated() where level > threshold {
            speechFrames += 1
            if first == nil { first = index }
            last = index
        }
        let minFrames = max(1, minSpeechMs / frameMs)
        guard let first, let last, speechFrames >= minFrames else {
            return SpeechAnalysis(hasSpeech: false, speechRange: 0..<samples.count)
        }
        let pad = Int(sampleRate) * paddingMs / 1000
        let start = max(0, first * frame - pad)
        let end = min(samples.count, (last + 1) * frame + pad)
        return SpeechAnalysis(hasSpeech: true, speechRange: start..<end)
    }

    /// Boosts quiet recordings so the peak sits around -3 dBFS (gain capped at 8x).
    public static func normalized(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > 0.0005, peak < 0.5 else { return samples }
        let gain = min(8, 0.7 / peak)
        return samples.map { $0 * gain }
    }

    /// Loads any audio file AVFoundation understands and converts it to 16 kHz mono float samples.
    public static func loadAudioFile(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw EngineError.transcriptionFailed("Unsupported audio format")
        }
        try file.read(into: inBuffer)
        let capacity = AVAudioFrameCount(Double(inBuffer.frameLength) * sampleRate / inFormat.sampleRate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else {
            throw EngineError.transcriptionFailed("Could not allocate audio buffer")
        }
        var delivered = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in
            if delivered {
                status.pointee = .endOfStream
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return inBuffer
        }
        if let error { throw error }
        guard let channel = outBuffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
    }
}
