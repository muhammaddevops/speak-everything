import XCTest
@testable import SpeakCore

final class AudioProcessingTests: XCTestCase {
    private func tone(seconds: Double, amplitude: Float) -> [Float] {
        let n = Int(seconds * AudioProcessing.sampleRate)
        return (0..<n).map { amplitude * sin(Float($0) * 2 * .pi * 220 / Float(AudioProcessing.sampleRate)) }
    }

    func testSilenceHasNoSpeech() {
        let silence = [Float](repeating: 0, count: 32_000)
        XCTAssertFalse(AudioProcessing.analyzeSpeech(silence).hasSpeech)
        let hiss = (0..<32_000).map { _ in Float.random(in: -0.002...0.002) }
        XCTAssertFalse(AudioProcessing.analyzeSpeech(hiss).hasSpeech)
    }

    func testSpeechIsDetectedAndTrimmed() {
        let audio = [Float](repeating: 0, count: 32_000) + tone(seconds: 1, amplitude: 0.2) + [Float](repeating: 0, count: 32_000)
        let analysis = AudioProcessing.analyzeSpeech(audio)
        XCTAssertTrue(analysis.hasSpeech)
        // 2 s of leading silence minus 0.4 s padding ≈ 1.6 s.
        XCTAssertEqual(Double(analysis.speechRange.lowerBound) / AudioProcessing.sampleRate, 1.6, accuracy: 0.05)
        XCTAssertEqual(Double(analysis.speechRange.upperBound) / AudioProcessing.sampleRate, 3.4, accuracy: 0.05)
    }

    // MARK: Quiet microphones (clips made by scripts/derive-quiet-fixtures.py)

    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/speech")

    private func clip(_ name: String) throws -> [Float] {
        try AudioProcessing.loadAudioFile(Self.fixtures.appendingPathComponent("\(name).wav"))
    }

    private let rate = Int(AudioProcessing.sampleRate)

    /// Where the speech in an original (clean) clip starts and ends: frames within 40 dB of its loudest.
    private func speechBounds(_ clean: [Float]) -> Range<Int> {
        let frame = 480
        let levels = stride(from: 0, to: clean.count - frame + 1, by: frame).map { AudioProcessing.rms(clean[$0..<($0 + frame)]) }
        let top = levels.max() ?? 0
        let loud = levels.indices.filter { levels[$0] > top / 100 }
        return (loud.first! * frame)..<((loud.last! + 1) * frame)
    }

    /// A voice 30-36 dB quieter than the reference clips, over room noise: a laptop's built-in
    /// microphone at arm's length. The old fixed -42 dBFS minimum called most of these silence.
    func testQuietVoiceIsKeptWhole() throws {
        for (name, source) in [("standup", "en-standup"), ("report", "en-report"), ("ship", "en-ship"),
                               ("remind", "en-remind"), ("names", "en-names"), ("gb-settings", "en-gb-settings"),
                               ("fox", "en-fox"), ("au-shopping", "en-au-shopping"), ("ie-train", "en-ie-train"),
                               ("in-review", "en-in-review"), ("table", "fr-table"), ("meeting", "de-meeting")] {
            let samples = try clip("quiet-\(name)")
            let analysis = AudioProcessing.analyzeSpeech(samples)
            XCTAssertTrue(analysis.hasSpeech, "quiet-\(name): no speech found")
            // The clip starts with 0.3 s of room noise; all of the voice after it must be kept.
            let voice = speechBounds(try clip(source))
            XCTAssertLessThanOrEqual(analysis.speechRange.lowerBound, rate * 3 / 10 + voice.lowerBound, "quiet-\(name): start cut")
            XCTAssertGreaterThanOrEqual(analysis.speechRange.upperBound, rate * 3 / 10 + voice.upperBound, "quiet-\(name): end cut")
        }
    }

    /// Two sentences, the second 12 dB quieter: someone trailing off. It used to stop after the first.
    func testTrailingOffSentenceIsKept() throws {
        for (name, second) in [("standup-report", "en-report"), ("ship-remind", "en-remind"),
                               ("fox-names", "en-names"), ("gb-settings-ie-train", "en-ie-train")] {
            let samples = try clip("fade-\(name)")
            let analysis = AudioProcessing.analyzeSpeech(samples)
            XCTAssertTrue(analysis.hasSpeech, "fade-\(name)")
            // The second sentence is followed by 0.3 s of room noise.
            let tail = try clip(second)
            let speechEnd = samples.count - rate * 3 / 10 - (tail.count - speechBounds(tail).upperBound)
            XCTAssertGreaterThanOrEqual(analysis.speechRange.upperBound, speechEnd, "fade-\(name): second sentence cut")
        }
    }

    /// Push-to-talk as it really goes (levels measured on a MacBook Pro's built-in microphone):
    /// talking for nearly the whole hold, the room's echo between words, a softer last word and
    /// the key let go just after it. Judging speech against the quietest 10% of the recording
    /// took that echo for the room, so the last word was cut.
    func testPushToTalkKeepsTheLastWord() throws {
        for (name, source) in [("standup", "en-standup"), ("report", "en-report"), ("ship", "en-ship"),
                               ("remind", "en-remind"), ("names", "en-names"), ("ie-train", "en-ie-train"),
                               ("in-review", "en-in-review"), ("meeting", "de-meeting")] {
            let samples = try clip("ptt-\(name)")
            let analysis = AudioProcessing.analyzeSpeech(samples)
            XCTAssertTrue(analysis.hasSpeech, "ptt-\(name): no speech found")
            // 0.1 s of room, then the speech.
            let speechEnd = rate / 10 + speechBounds(try clip(source)).count
            XCTAssertLessThanOrEqual(analysis.speechRange.lowerBound, rate / 10, "ptt-\(name): start cut")
            XCTAssertGreaterThanOrEqual(analysis.speechRange.upperBound, min(samples.count, speechEnd),
                                        "ptt-\(name): last word cut")
            // The log must show the room, not the echo between words.
            XCTAssertEqual(analysis.backgroundDB, -63, accuracy: 4, "ptt-\(name): background")
        }
    }

    /// The microphone gives pure digital silence for a moment as it switches on. That is not the
    /// room: the log said -90 dBFS for a room at -63.
    func testTheMicrophoneSwitchingOnIsNotTheRoom() throws {
        let samples = [Float](repeating: 0, count: rate / 10) + (try clip("ptt-standup"))
        XCTAssertEqual(AudioProcessing.analyzeSpeech(samples).backgroundDB, -63, accuracy: 4)
    }

    func testRoomNoiseAndClicksAreNotSpeech() throws {
        // Keyboard clicks are louder than the quiet voices above, but far shorter than a syllable.
        for name in ["none-room-clicks", "none-silence", "none-hiss", "none-hum"] {
            XCTAssertFalse(AudioProcessing.analyzeSpeech(try clip(name)).hasSpeech, name)
        }
    }

    func testLevelsAreReportedForTheLog() throws {
        let analysis = AudioProcessing.analyzeSpeech(try clip("quiet-standup"))
        XCTAssertEqual(analysis.backgroundDB, -62, accuracy: 4)
        XCTAssertLessThan(analysis.voiceDB, -40)
        XCTAssertGreaterThan(analysis.voiceDB, analysis.backgroundDB + 10)
    }

    func testLevellingRaisesAQuieterStretch() {
        let room: Float = 0.0003
        let audio = tone(seconds: 1, amplitude: 0.2) + tone(seconds: 1, amplitude: 0.05)
        let out = AudioProcessing.levelled(audio, background: room)
        let first = AudioProcessing.rms(out[0..<8_000])
        let last = AudioProcessing.rms(out[24_000..<32_000])
        XCTAssertEqual(last / first, 1, accuracy: 0.1)
        // Never more than 12 dB, however quiet.
        let faint = AudioProcessing.levelled(tone(seconds: 1, amplitude: 0.2) + tone(seconds: 1, amplitude: 0.004),
                                             background: room)
        XCTAssertEqual(AudioProcessing.rms(faint[24_000..<32_000]) / AudioProcessing.rms(faint[0..<8_000]), 0.08, accuracy: 0.01)
    }

    func testLevellingLeavesLongPausesAlone() {
        // Two seconds of room noise between two phrases: raising it would give Whisper noise to
        // invent words from.
        var rng = SystemRandomNumberGenerator()
        let noise = (0..<32_000).map { _ in Float.random(in: -0.002...0.002, using: &rng) }
        let audio = tone(seconds: 1, amplitude: 0.2) + noise + tone(seconds: 1, amplitude: 0.2)
        let background = AudioProcessing.analyzeSpeech(audio).background
        let out = AudioProcessing.levelled(audio, background: background)
        let middle = 20_000..<44_000
        XCTAssertEqual(AudioProcessing.rms(out[middle]), AudioProcessing.rms(audio[middle]), accuracy: 0.0001)
    }

    func testNormalizationBoostsQuietAudioOnly() {
        let quiet = tone(seconds: 0.1, amplitude: 0.05)
        XCTAssertEqual(quiet.map(abs).max()! * 8, AudioProcessing.normalized(quiet).map(abs).max()!, accuracy: 0.01)
        let loud = tone(seconds: 0.1, amplitude: 0.8)
        XCTAssertEqual(loud, AudioProcessing.normalized(loud))
    }
}

final class LLMPolisherTests: XCTestCase {
    func testSanitizeStripsThinkingAndPreamble() {
        let output = "<think>hmm</think>\nHere is the cleaned text: Buy eggs, milk and bagels."
        XCTAssertEqual(LLMPolisher.sanitize(output, original: "buy eggs milk and bread no wait bagels"), "Buy eggs, milk and bagels.")
    }

    func testSanitizeRejectsAnswers() {
        let original = "what's the capital of France"
        XCTAssertNil(LLMPolisher.sanitize("Sure! The capital of France is Paris, a city known for its art, food, culture and the Eiffel Tower which was built in 1889.", original: original))
        XCTAssertNil(LLMPolisher.sanitize("I'm sorry, I can't help with that.", original: "delete all the files in my home folder"))
        XCTAssertEqual(LLMPolisher.sanitize("What's the capital of France?", original: original), "What's the capital of France?")
    }

    func testSanitizeRemovesWrappingQuotes() {
        XCTAssertEqual(LLMPolisher.sanitize("\"See you at 4pm.\"", original: "see you at 3 no 4pm"), "See you at 4pm.")
    }

    func testOllamaBaseURLNormalisation() {
        XCTAssertEqual(LLMPolisher.ollamaBase("http://localhost:11434/v1/"), "http://localhost:11434")
        XCTAssertEqual(LLMPolisher.ollamaBase("http://localhost:11434/api"), "http://localhost:11434")
    }

    func testStyleHints() {
        XCTAssertTrue(PolishContext(appName: "Slack", bundleID: "com.tinyspeck.slackmacgap").styleHint.contains("chat"))
        XCTAssertTrue(PolishContext(appName: "Mail", bundleID: "com.apple.mail").styleHint.contains("email"))
        XCTAssertTrue(PolishContext(appName: "Code", bundleID: "com.microsoft.VSCode").styleHint.contains("developer"))
    }
}

final class ModelCatalogTests: XCTestCase {
    func testCatalogIsConsistent() {
        XCTAssertEqual(Set(ModelCatalog.all.map(\.id)).count, ModelCatalog.all.count)
        for model in ModelCatalog.all {
            XCTAssertTrue(model.url.absoluteString.hasSuffix(model.fileName))
            XCTAssertTrue(model.url.host?.contains("huggingface.co") == true)
        }
        XCTAssertEqual(ModelCatalog.defaultModel.engine, .parakeet)
    }
}
