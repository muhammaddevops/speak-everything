import XCTest
@testable import SpeakText

final class TextPostProcessorTests: XCTestCase {
    private func clean(_ text: String, _ options: PostProcessingOptions = PostProcessingOptions()) -> String {
        TextPostProcessor.process(text, options: options)
    }

    func testRemovesFillersAndRecapitalises() {
        XCTAssertEqual(clean("Um, so I think we should go."), "So I think we should go.")
        XCTAssertEqual(clean("So um I was thinking that, uh, we should move it."), "So I was thinking that we should move it.")
        XCTAssertEqual(clean("I, uh, think so."), "I think so.")
        XCTAssertEqual(clean("It works. Uh, mostly."), "It works. Mostly.")
        XCTAssertEqual(clean("Hmm, that's interesting."), "That's interesting.")
        XCTAssertEqual(clean("I think, um."), "I think.")
    }

    func testKeepsRealWordsThatLookLikeFillers() {
        XCTAssertEqual(clean("The umbrella is under the hummingbird feeder."), "The umbrella is under the hummingbird feeder.")
        XCTAssertEqual(clean("Uh-huh, that's right."), "Uh-huh, that's right.")
    }

    func testFillerRemovalCanBeDisabled() {
        let options = PostProcessingOptions(removeFillers: false)
        XCTAssertEqual(clean("Um, hello.", options), "Um, hello.")
    }

    func testStripsNonSpeechTagsAndHallucinations() {
        XCTAssertEqual(clean("[BLANK_AUDIO]"), "")
        XCTAssertEqual(clean("(music) Hello there."), "Hello there.")
        XCTAssertEqual(clean("Thanks for watching!"), "")
        XCTAssertEqual(clean("♪ ♪"), "")
        XCTAssertEqual(clean("."), "")
        // What Whisper wrote for breathing and for keyboard clicks in the quiet-microphone clips.
        XCTAssertEqual(clean(" you"), "")
        XCTAssertEqual(clean("You."), "")
        XCTAssertEqual(clean("ご視聴ありがとうございました"), "")
        XCTAssertEqual(clean("Sous-titres réalisés par la communauté d'Amara.org"), "")
        // Legitimate short dictations survive.
        XCTAssertEqual(clean("Thank you."), "Thank you.")
        XCTAssertEqual(clean("You did it."), "You did it.")
    }

    func testVoiceCommands() {
        let options = PostProcessingOptions(voiceCommands: true)
        XCTAssertEqual(clean("First item. New line. second item.", options), "First item.\nSecond item.")
        XCTAssertEqual(clean("Hello team, new paragraph, the update is ready.", options), "Hello team\n\nThe update is ready.")
        XCTAssertEqual(clean("I added a new line to the file.", PostProcessingOptions()), "I added a new line to the file.")
    }

    func testReplacementsAndVocabulary() {
        let options = PostProcessingOptions(
            vocabulary: ["Kubernetes", "SpeakEverything"],
            replacements: Replacement.parseList("my email -> me@example.com\nsmiley face => 🙂")
        )
        XCTAssertEqual(clean("Deploy it on kubernetes and email my email.", options), "Deploy it on Kubernetes and email me@example.com.")
        XCTAssertEqual(clean("I love speakeverything smiley face", options), "I love SpeakEverything 🙂")
    }

    func testParseVocabulary() {
        XCTAssertEqual(TextPostProcessor.parseVocabulary("Kubernetes, Siobhan\n  Ollama ,,"), ["Kubernetes", "Siobhan", "Ollama"])
    }

    func testInsertionSpacing() {
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("Hello", before: "d", after: nil), " Hello")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("Hello", before: " ", after: nil), "Hello")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("Hello", before: "\n", after: nil), "Hello")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("Hello", before: nil, after: nil), "Hello")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("Hello", before: "(", after: ")"), "Hello")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion(", and more", before: "s", after: nil), ", and more")
        XCTAssertEqual(TextPostProcessor.adjustForInsertion("quick", before: " ", after: "b"), "quick ")
    }
}
