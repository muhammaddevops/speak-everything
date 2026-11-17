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
