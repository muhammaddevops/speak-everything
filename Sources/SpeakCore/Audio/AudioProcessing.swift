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
        /// The room's background level (10th percentile of 30 ms frames) and the loud end of the
        /// recording (90th percentile), as RMS.
        public var background: Float = 0
        public var voice: Float = 0

        /// The same in dBFS. Numbers only, for the log.
        public var backgroundDB: Float { AudioProcessing.decibels(background) }
        public var voiceDB: Float { AudioProcessing.decibels(voice) }
    }

    /// Below this a frame never counts as speech, whatever the background (about -60 dBFS).
    static let absoluteFloor: Float = 0.001

    /// Energy-based voice activity detection, judged against the recording's own background noise.
    /// Used to skip recordings with no speech (which make Whisper invent text) and to trim the
    /// silence around it.
    ///
    /// A laptop's built-in microphone hears a voice at arm's length at around -45 to -55 dBFS, so
    /// a fixed minimum level must sit well below that. What separates speech from a quiet room is
    /// its level above that room's background, and that it lasts: clicks and knocks are shorter
    /// than a syllable.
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
        let voice = sorted[sorted.count * 9 / 10]
        let background = roomLevel(levels, sorted: sorted)
        var analysis = SpeechAnalysis(hasSpeech: false, speechRange: 0..<samples.count,
                                      background: background, voice: voice)
        // Speech: 11 dB above the room, or less if the voice itself is quiet (but always 6 dB).
        // Its quieter edges: 6 dB above the room.
        let threshold = max(absoluteFloor, min(background * 3.5, max(background * 2, voice / 4)))
        let edgeThreshold = max(absoluteFloor, background * 2)

        // Only runs of at least 90 ms count, so keyboard clicks and knocks never do.
        let minRun = max(1, 90 / frameMs)
        var first: Int?
        var last: Int?
        var speechFrames = 0
        var runStart: Int?
        for index in 0...levels.count {
            if index < levels.count, levels[index] > threshold {
                if runStart == nil { runStart = index }
                continue
            }
            guard let start = runStart else { continue }
            runStart = nil
            guard index - start >= minRun else { continue }
            speechFrames += index - start
            if first == nil { first = start }
            last = index - 1
        }
        let minFrames = max(1, minSpeechMs / frameMs)
        guard var first, var last, speechFrames >= minFrames else { return analysis }

        // Keep soft sounds next to the speech, such as a last word trailing off, across the short
        // gaps between words.
        let bridge = max(1, 300 / frameMs)
        var j = first - 1
        while j >= 0, first - j <= bridge {
            if levels[j] > edgeThreshold { first = j }
            j -= 1
        }
        j = last + 1
        while j < levels.count, j - last <= bridge {
            if levels[j] > edgeThreshold { last = j }
            j += 1
        }

        let pad = Int(sampleRate) * paddingMs / 1000
        analysis.hasSpeech = true
        analysis.speechRange = max(0, first * frame - pad)..<min(samples.count, (last + 1) * frame + pad)
        return analysis
    }

    /// The room's own level: the quietest 90 ms of the recording, or the quietest 10% of frames
    /// if that is lower. In push-to-talk you often talk for nearly the whole recording, so the
    /// quietest 10% alone can be the echo between your words, 12 dB under your voice.
    static func roomLevel(_ levels: [Float], sorted: [Float], window: Int = 3) -> Float {
        var quietest = sorted[sorted.count / 10]
        guard levels.count >= window else { return quietest }
        // Skip digital silence (below -80 dBFS): the microphone switching on, not the room.
        let silence: Float = 0.0001
        var run = 0
        var sum: Float = 0
        for k in 0..<levels.count {
            guard levels[k] >= silence else {
                run = 0
                sum = 0
                continue
            }
            run += 1
            sum += levels[k] * levels[k]
            if run > window { sum -= levels[k - window] * levels[k - window] }
            if run >= window { quietest = min(quietest, (max(0, sum) / Float(window)).squareRoot()) }
        }
        return quietest
    }

    static func decibels(_ level: Float) -> Float {
        level > 0 ? max(-120, 20 * log10(level)) : -120
    }

    /// Evens out the loudness, then boosts quiet recordings so the peak sits around -3 dBFS
    /// (that boost capped at 8x). `background` is the room's level from `analyzeSpeech`, measured
    /// over the whole recording; stretches no louder than it are left alone.
    public static func normalized(_ samples: [Float], background: Float? = nil) -> [Float] {
        let levelled = levelled(samples, background: background)
        var peak: Float = 0
        for s in levelled { peak = max(peak, abs(s)) }
        guard peak > 0.0005, peak < 0.5 else { return levelled }
        let gain = min(8, 0.7 / peak)
        return levelled.map { $0 * gain }
    }

    /// Raises stretches that are quieter than the loudest speech (a sentence trailing off) by up
    /// to 12 dB, so the model doesn't take them for background. Gains change smoothly, frame to
    /// frame, and follow the loudest sound within a quarter of a second, so the gaps between
    /// words aren't pumped up. A long pause, no louder than the room, is left as it is: raising
    /// room noise gives Whisper something to invent words from.
    static func levelled(_ samples: [Float], background: Float? = nil,
                         frame: Int = 480, reach: Int = 8, maxBoost: Float = 4) -> [Float] {
        let count = samples.count / frame
        guard count >= 3 else { return samples }
        var levels = [Float](repeating: 0, count: count)
        for f in 0..<count { levels[f] = rms(samples[(f * frame)..<((f + 1) * frame)]) }
        let sorted = levels.sorted()
        let loud = sorted[count * 9 / 10]
        guard loud > absoluteFloor else { return samples }
        let room = max(absoluteFloor, (background ?? sorted[count / 10]) * 2)

        var gains = [Float](repeating: 1, count: count)
        for f in 0..<count {
            let envelope = levels[max(0, f - reach)...min(count - 1, f + reach)].max() ?? loud
            guard envelope > room else { continue }
            gains[f] = min(maxBoost, max(1, loud / envelope))
        }
        guard gains.contains(where: { $0 > 1.01 }) else { return samples }

        var out = samples
        for j in 0..<samples.count {
            // Interpolate between frame centres.
            let position = (Float(j) - Float(frame) / 2) / Float(frame)
            let f = min(count - 1, max(0, Int(position.rounded(.down))))
            let next = min(count - 1, f + 1)
            let t = min(1, max(0, position - Float(f)))
            out[j] = samples[j] * (gains[f] * (1 - t) + gains[next] * t)
        }
        return out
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
