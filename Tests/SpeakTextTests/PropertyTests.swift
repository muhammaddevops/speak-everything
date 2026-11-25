import XCTest
@testable import SpeakText

/// Deterministic pseudo-random numbers, so a failure always reproduces.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Thousands of random inputs through the text pipeline: it must never crash, never let a
/// control character through, and give the same answer when run twice.
final class TextPropertyTests: XCTestCase {
    private static let pieces = [
        "um", "uh", "so", "like", "you know", "new line", "new paragraph", "hello", "world", ",", ".", "?", "!",
        " ", "  ", "\n", "\t", "\u{1B}[31m", "\u{0}", "\u{7F}", "\u{9B}", "\u{202E}", "\u{200D}", "\u{200C}",
        "👨‍👩‍👧", "é", "ß", "İ", "ﬁ", "میں", "ہوں", "中文", "(", ")", "[", "]", "*", "$1", "\\", "\\n", "^", "|",
        "[Music]", "(laughs)", "♪", "Thank you.", "I", "i", "OK", "e.g.", "3.5", "-", "…", "\"", "“", "”", "'",
    ]

    private func randomText(_ rng: inout SplitMix64) -> String {
        (0..<Int.random(in: 0...24, using: &rng)).map { _ in Self.pieces.randomElement(using: &rng)! }.joined(separator: Bool.random(using: &rng) ? " " : "")
    }

    func testCleanUpNeverCrashesAndNeverLeaksControlCharacters() {
        var rng = SplitMix64(state: 2026)
        let rules = Replacement.parseList("my email -> me@example.com\n.* -> $0\\n\nhello -> \\\\ hi $1")
        for i in 0..<2_000 {
            let input = randomText(&rng)
            let options = PostProcessingOptions(removeFillers: i % 2 == 0, voiceCommands: i % 3 == 0,
                                                vocabulary: ["SpeakEverything", "e.g.", "C++"], replacements: rules)
            let out = TextPostProcessor.process(input, options: options)
            XCTAssertFalse(out.unicodeScalars.contains(where: TextSafety.isUnsafe), "control character in \(out.debugDescription) from \(input.debugDescription)")
            let terminal = TextSafety.prepareForPaste(out, bundleID: "com.apple.Terminal")
            XCTAssertFalse(terminal.contains("\n"), "newline for a terminal from \(input.debugDescription)")
            _ = TextPostProcessor.adjustForInsertion(out, before: input.last, after: input.first)
            _ = PolishText.sanitize(randomText(&rng), original: input)
        }
    }

    /// Realistic dictations (words, fillers, punctuation, voice commands) give the same text when
    /// cleaned twice. Arbitrary character soup isn't expected to.
    func testCleanUpOfRealisticSpeechIsStableWhenRunTwice() {
        let words = ["um", "uh", "so", "like", "you know", "I", "think", "we", "should", "move", "the", "meeting",
                     "hello", "world", ",", ".", "?", "!", "new line", "new paragraph", "Thank you", "OK", "3.5"]
        var rng = SplitMix64(state: 7)
        var unstable: [String] = []
        for _ in 0..<3_000 {
            let input = (0..<Int.random(in: 1...16, using: &rng)).map { _ in words.randomElement(using: &rng)! }.joined(separator: " ")
            let options = PostProcessingOptions(voiceCommands: Bool.random(using: &rng))
            let once = TextPostProcessor.process(input, options: options)
            if TextPostProcessor.process(once, options: options) != once { unstable.append(input) }
        }
        XCTAssertTrue(unstable.isEmpty, "\(unstable.count) inputs change on a second pass, e.g. \(unstable.prefix(3).map(\.debugDescription))")
    }

    /// Ten minutes of speech (the recording limit) is about 12 KB of text. The clean-up grows
    /// faster than linearly (40 KB takes ~0.3 s in a debug build), which is fine at this size.
    func testTheLongestPossibleDictationIsCleanedQuickly() {
        let long = String(repeating: "um so this is a long dictation, uh, that goes on and on. ", count: 210) // ~12 KB
        let start = Date()
        let out = TextPostProcessor.process(long, options: PostProcessingOptions())
        XCTAssertFalse(out.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }
}

/// Every key sequence up to five events long, at three different speeds, in both modes.
final class HotkeyExhaustiveTests: XCTestCase {
    private let inputs: [HotkeyInput] = [.triggerDown, .triggerUp, .otherKey, .escape]
    private let gaps: [TimeInterval] = [0.05, 0.35, 1.2]

    func testNoSequenceBreaksTheRules() {
        var checked = 0
        for mode in [ActivationMode.holdOrDoubleTap, .toggle] {
            var path: [(HotkeyInput, TimeInterval)] = []
            func walk(_ depth: Int) {
                if depth == 5 { check(path, mode: mode); checked += 1; return }
                for input in inputs {
                    for gap in gaps {
                        path.append((input, gap))
                        walk(depth + 1)
                        path.removeLast()
                    }
                }
            }
            walk(0)
        }
        XCTAssertEqual(checked, 2 * 248_832)
    }

    private func check(_ sequence: [(HotkeyInput, TimeInterval)], mode: ActivationMode) {
        var machine = HotkeyStateMachine(mode: mode)
        var time: TimeInterval = 100
        var recording = false
        var handsFree = false
        for (input, gap) in sequence {
            time += gap
            let (action, swallow) = machine.handle(input, at: time)
            switch action {
            case .start(let free):
                if recording { return fail("started twice", sequence, mode) }
                recording = true
                handsFree = free
            case .stop, .cancel, .discard:
                recording = false
            case .none:
                break
            }
            if input == .escape && action == .none && recording { return fail("Esc didn't cancel", sequence, mode) }
            if swallow && input != .escape { return fail("swallowed a key other than Esc", sequence, mode) }
            if swallow && action != .cancel { return fail("swallowed Esc without cancelling", sequence, mode) }
            if input == .otherKey && recording && !handsFree && mode == .holdOrDoubleTap {
                return fail("kept recording through a shortcut", sequence, mode)
            }
        }
        machine.reset()
        if case .start = machine.handle(.triggerUp, at: time + 5).action { fail("key-up after reset started", sequence, mode) }
    }

    private func fail(_ rule: String, _ sequence: [(HotkeyInput, TimeInterval)], _ mode: ActivationMode) {
        XCTFail("\(rule) in \(mode) after \(sequence.map { "\($0.0)+\($0.1)" })")
    }
}
