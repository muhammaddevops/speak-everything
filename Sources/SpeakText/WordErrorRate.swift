import Foundation

/// Word error rate: (substitutions + deletions + insertions) / words in the reference, after
/// lowercasing and removing punctuation. Used by the speech accuracy tests.
public enum WordErrorRate {
    public static func words(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "[’']", with: "'", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    /// Word-level edit distance between reference and hypothesis.
    public static func errors(reference: [String], hypothesis: [String]) -> Int {
        if reference.isEmpty { return hypothesis.count }
        var previous = Array(0...hypothesis.count)
        for (i, ref) in reference.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: hypothesis.count)
            for (j, hyp) in hypothesis.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (ref == hyp ? 0 : 1))
            }
            previous = current
        }
        return previous[hypothesis.count]
    }

    public static func rate(reference: String, hypothesis: String) -> Double {
        let ref = words(reference)
        let errors = errors(reference: ref, hypothesis: words(hypothesis))
        return ref.isEmpty ? (errors == 0 ? 0 : 1) : Double(errors) / Double(ref.count)
    }
}
