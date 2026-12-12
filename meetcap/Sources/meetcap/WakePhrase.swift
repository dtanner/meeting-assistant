import Foundation

/// Finds a wake phrase in a transcribed line, allowing for the ways ASR spells a made-up name.
///
/// Words of three letters or fewer ("hey") must match exactly, apart from i/y and a/e ("hei", "hay"): they are common,
/// and one letter off is another common word ("they", "he"). Longer words also match when they sound alike (`sound`), or are one letter off. The phrase run
/// together as one word ("Heyotto") matches too.
struct WakePhraseMatcher {
    private let phrases: [[String]]

    init(phrases: [String]) {
        self.phrases = phrases.map { $0.split(whereSeparator: \.isWhitespace).map(Self.normalize).filter { !$0.isEmpty } }
            .filter { !$0.isEmpty }
    }

    /// The text after the first wake phrase in `line` (empty if nothing follows), or nil without a match.
    func instruction(in line: String) -> String? {
        let tokens = line.split(whereSeparator: \.isWhitespace)
        let words = tokens.map(Self.normalize)
        for start in words.indices {
            for phrase in phrases {
                guard let end = Self.match(phrase, words, at: start) else { continue }
                guard end < tokens.endIndex else { return "" }
                return String(line[tokens[end].startIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    /// The index after the phrase if it matches at `start`.
    private static func match(_ phrase: [String], _ words: [String], at start: Int) -> Int? {
        if phrase.count > 1, alike(words[start], phrase.joined()) { return start + 1 }
        guard start + phrase.count <= words.count else { return nil }
        for (offset, expected) in phrase.enumerated() where !alike(words[start + offset], expected) { return nil }
        return start + phrase.count
    }

    private static func alike(_ heard: String, _ expected: String) -> Bool {
        if heard == expected { return true }
        guard expected.count > 3, heard.count > 2 else { return shortKey(heard) == shortKey(expected) }
        return sound(heard) == sound(expected) || editDistance(heard, expected) <= 1
    }

    private static func shortKey(_ word: String) -> String {
        word.replacingOccurrences(of: "i", with: "y").replacingOccurrences(of: "a", with: "e")
    }

    /// Lowercase without punctuation at the ends; inner hyphens stay, so "auto-deploy" is not "auto".
    static func normalize(_ word: some StringProtocol) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }

    /// A coarse sound key: "otto", "auto" and "oddo" share one, "audio", "ada" and "out" do not. d counts as t,
    /// repeated consonants as one, and a vowel group as O if it has an o or u, else A if it has an a, else E.
    static func sound(_ word: String) -> String {
        var key = ""
        var vowels = ""
        func closeGroup() {
            guard !vowels.isEmpty else { return }
            // A group is named by how it starts when that is e or i: the "io" of "audio" is not the "o" of "auto".
            if vowels.hasPrefix("i") || vowels.hasPrefix("e") {
                key += "E"
            } else {
                key += vowels.contains { "ou".contains($0) } ? "O" : "A"
            }
            vowels = ""
        }
        for character in word {
            if "aeiouy".contains(character) {
                vowels.append(character)
            } else {
                closeGroup()
                let c = character == "d" ? "t" : character
                if key.last != c { key.append(c) }
            }
        }
        closeGroup()
        return key
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var diagonal = row[0]
            row[0] = i + 1
            for j in 0..<b.count {
                let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
