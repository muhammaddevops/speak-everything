import Foundation

/// A user-defined "say X, type Y" rule.
public struct Replacement: Codable, Hashable, Sendable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }

    /// Parses lines such as `speak everything -> SpeakEverything` (also accepts `=>` and `→`).
    public static func parseList(_ text: String) -> [Replacement] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let line = String(line)
            for separator in ["=>", "->", "→"] {
                if let range = line.range(of: separator) {
                    let from = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                    let to = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                        .replacingOccurrences(of: "\\n", with: "\n")
                    return from.isEmpty ? nil : Replacement(from: from, to: to)
                }
            }
            return nil
        }
    }
}

public struct PostProcessingOptions: Sendable {
    public var removeFillers: Bool
    public var voiceCommands: Bool
    public var vocabulary: [String]
    public var replacements: [Replacement]

    public init(removeFillers: Bool = true,
                voiceCommands: Bool = false,
                vocabulary: [String] = [],
                replacements: [Replacement] = []) {
        self.removeFillers = removeFillers
        self.voiceCommands = voiceCommands
        self.vocabulary = vocabulary
        self.replacements = replacements
    }
}

/// Fast, deterministic clean-up applied to every transcript (no LLM required).
public enum TextPostProcessor {

    public static func process(_ text: String, options: PostProcessingOptions) -> String {
        var t = stripNonSpeechTags(text)
        if isKnownHallucination(t) { return "" }
        if options.removeFillers { t = removeFillers(t) }
        if options.voiceCommands { t = applyVoiceCommands(t) }
        t = applyVocabularyCasing(t, vocabulary: options.vocabulary)
        t = applyReplacements(t, options.replacements)
        return TextSafety.removeControlCharacters(tidy(t))
    }

    /// Splits a free-form vocabulary field (commas or new lines) into terms.
    public static func parseVocabulary(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Steps

    static func stripNonSpeechTags(_ text: String) -> String {
        var t = text
        let sounds = "music|applause|laughter|laughs|laughing|silence|inaudible|noise|coughs?|coughing|sighs?|background|blank|static|beep"
        t = t.replacingOccurrences(of: "\\[[^\\]]{0,40}\\]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?i)\\([^)]{0,20}(?:\(sounds))[^)]{0,20}\\)", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?i)\\*\\s*(?:\(sounds))\\s*\\*", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[♪♫]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "^\\s*>>\\s*", with: "", options: .regularExpression)
        return t
    }

    private static let hallucinations: Set<String> = [
        "thanks for watching", "thank you for watching", "thank you so much for watching",
        "thanks for watching and see you next time", "please subscribe", "like and subscribe",
        "subtitles by the amaraorg community", "transcription by castingwords",
        "subtitles by", "captions by", "translated by",
        // Whisper's most common output for breathing or room noise. Only ever dropped as the whole
        // dictation, so "Thank you" and "You did it" are untouched.
        "you",
        // The same subtitle credits in other languages (matched after lower-casing and removing
        // punctuation and digits).
        "ご視聴ありがとうございました", "시청해주셔서 감사합니다", "谢谢观看", "字幕由amaraorg社区提供",
        "untertitel im auftrag des zdf", "untertitel der amaraorgcommunity",
        "soustitres réalisés par la communauté damaraorg", "subtítulos realizados por la comunidad de amaraorg",
        "продолжение следует",
    ]

    static func isKnownHallucination(_ text: String) -> Bool {
        let normalized = text.lowercased()
            .unicodeScalars.filter { CharacterSet.letters.contains($0) || $0 == " " }
            .map(String.init).joined()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return hallucinations.contains(normalized)
    }

    private static let fillerRegex = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}'’\\-])(?:u+m+|u+h+m*|e+r+m+|h+m+|m+h+m+|m{2,})(?![\\p{L}\\p{N}'’\\-])(\\s*,)?\\s*",
        options: [.caseInsensitive]
    )

    static func removeFillers(_ text: String) -> String {
        let result = NSMutableString(string: text)
        let matches = fillerRegex.matches(in: text, range: NSRange(location: 0, length: result.length))
        for match in matches.reversed() {
            var range = match.range
            let filler = result.substring(with: range)
            let hadTrailingComma = match.range(at: 1).location != NSNotFound

            let prefix = result.substring(to: range.location)
            let trimmedPrefix = prefix.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression)
            let atSentenceStart = trimmedPrefix.isEmpty || trimmedPrefix.last.map { ".!?\n".contains($0) } == true
            var replacement = ""

            // "I, uh, think" -> "I think": swallow the comma that introduced the filler as well.
            if hadTrailingComma, trimmedPrefix.hasSuffix(",") {
                let newStart = (trimmedPrefix as NSString).length - 1
                range = NSRange(location: newStart, length: range.location + range.length - newStart)
                replacement = " "
            }
            result.replaceCharacters(in: range, with: replacement)

            if atSentenceStart, filler.first?.isUppercase == true {
                capitalizeFirstLetter(in: result, from: range.location)
            }
        }
        return result as String
    }

    private static func capitalizeFirstLetter(in string: NSMutableString, from location: Int) {
        var i = location
        while i < string.length {
            let ch = string.substring(with: NSRange(location: i, length: 1))
            if ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { i += 1; continue }
            string.replaceCharacters(in: NSRange(location: i, length: 1), with: ch.uppercased())
            return
        }
    }

    static func applyVoiceCommands(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: "(?i)[\\s,]*\\bnew paragraph\\b[\\s,.;:!?]*", with: "\n\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?i)[\\s,]*\\b(?:new ?line|next line)\\b[\\s,.;:!?]*", with: "\n", options: .regularExpression)
        // Capitalise the first letter of every new line.
        let result = NSMutableString(string: t)
        let regex = try! NSRegularExpression(pattern: "\\n(\\p{Ll})")
        for match in regex.matches(in: t, range: NSRange(location: 0, length: result.length)).reversed() {
            let r = match.range(at: 1)
            result.replaceCharacters(in: r, with: result.substring(with: r).uppercased())
        }
        return result as String
    }

    static func applyVocabularyCasing(_ text: String, vocabulary: [String]) -> String {
        var t = text
        for term in vocabulary where !term.isEmpty {
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: term) + "(?![\\p{L}\\p{N}])"
            t = t.replacingOccurrences(of: "(?i)" + pattern, with: NSRegularExpression.escapedTemplate(for: term), options: .regularExpression)
        }
        return t
    }

    static func applyReplacements(_ text: String, _ replacements: [Replacement]) -> String {
        var t = text
        for rule in replacements where !rule.from.isEmpty {
            let pattern = "(?i)(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: rule.from) + "(?![\\p{L}\\p{N}])"
            t = t.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: rule.to), options: .regularExpression)
        }
        return t
    }

    static func tidy(_ text: String) -> String {
        var t = text
        // Repeat until nothing changes, so stray runs like ", , !" fully collapse in one pass
        // and cleaning the result again gives the same text.
        for _ in 0..<4 {
            let before = t
            t = t.replacingOccurrences(of: "[ \\t]+([,.;:!?…])", with: "$1", options: .regularExpression)
            t = t.replacingOccurrences(of: ",[ \\t]*([.!?])", with: "$1", options: .regularExpression)
            t = t.replacingOccurrences(of: ",{2,}", with: ",", options: .regularExpression)
            if t == before { break }
        }
        t = t.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "^[\\s,;:]+", with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        // A transcript that is only punctuation (".", "…") is noise.
        if t.unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.contains($0) || CharacterSet.whitespaces.contains($0) }) {
            return ""
        }
        return t
    }

    // MARK: - Insertion context

    /// Adds the spaces needed to splice `text` cleanly between the characters around the cursor.
    public static func adjustForInsertion(_ text: String, before: Character?, after: Character?) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        let noSpaceAfter: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘", "/", "-", "@", "#", "$"]
        let attachesLeft: Set<Character> = [",", ".", ";", ":", "!", "?", ")", "]", "}", "…", "%", "'", "’"]
        if let before, !before.isWhitespace, !noSpaceAfter.contains(before),
           let first = result.first, !attachesLeft.contains(first) {
            result = " " + result
        }
        if let after, after.isLetter || after.isNumber {
            result += " "
        }
        return result
    }
}
