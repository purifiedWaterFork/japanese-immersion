import Foundation

/// Breaks long stretches of talk into card-sized lines. The text is cut into
/// phrases, each phrase is timed against the audio, and neighbours are joined
/// again only while the line stays short and unbroken by a pause.
enum CueSplitter {
    static let longest = 8.0
    static let widest = 40
    static let pause = 0.6
    private static let phraseLimit = 18

    private static let sentenceEnds: Set<Character> = ["。", "！", "？", "!", "?", "…"]
    private static let commas: Set<Character> = ["、", ",", "，", " ", "　"]
    // Clause endings first, then single particles, for speech written without punctuation.
    private static let clauseEnds = ["けれども", "けれど", "けども", "けど", "ですが", "ますが", "から", "ので", "のに", "たら", "ても", "って", "ですね", "ますね"]
    private static let particles: Set<Character> = ["は", "が", "を", "に", "で", "と", "て", "ね", "よ", "し"]

    static func phrases(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let ends = sentenceEnds.contains(character) || commas.contains(character)
            // Keep runs such as "?!" or "……" together.
            if ends, next.map({ !sentenceEnds.contains($0) && !commas.contains($0) }) ?? true {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.flatMap(shorten)
    }

    private static func shorten(_ phrase: String) -> [String] {
        let characters = Array(phrase)
        guard characters.count > phraseLimit else { return [phrase] }
        let cut = breakPoint(characters)
        return shorten(String(characters[..<cut])) + shorten(String(characters[cut...]))
    }

    private static func breakPoint(_ characters: [Character]) -> Int {
        let count = characters.count
        let allowed = 6...(count - 5)
        let nearest = { (candidates: [Int]) in candidates.min { abs($0 - count / 2) < abs($1 - count / 2) } }
        let clauses = allowed.filter { end in
            clauseEnds.contains { ending in
                end >= ending.count && String(characters[(end - ending.count)..<end]) == ending
            }
        }
        if let cut = nearest(clauses) { return cut }
        if let cut = nearest(allowed.filter { particles.contains(characters[$0 - 1]) }) { return cut }
        return count / 2
    }

    /// Phrase cues with times spread evenly across the original line, ready for alignment.
    static func explode(_ cue: Cue) -> [Cue] {
        let parts = phrases(cue.text)
        guard parts.count > 1 else { return [cue] }
        let total = Double(cue.text.count)
        var position = 0
        return parts.map { part in
            let start = cue.start + (cue.end - cue.start) * Double(position) / total
            position += part.count
            let end = cue.start + (cue.end - cue.start) * Double(position) / total
            return Cue(start: start, end: end, text: part)
        }
    }

    /// Joins timed phrases into lines.
    static func pack(_ phrases: [Cue]) -> [Cue] {
        var result: [Cue] = []
        for phrase in phrases {
            var piece = phrase
            piece.end = max(piece.end, piece.start + 0.1)
            if let last = result.last,
               !(last.text.last.map(sentenceEnds.contains) ?? false),
               piece.start - last.end < pause,
               piece.end - last.start <= longest,
               last.text.count + piece.text.count <= widest {
                result[result.count - 1].end = piece.end
                result[result.count - 1].text += piece.text
            } else {
                result.append(piece)
            }
        }
        return result.compactMap { cue in
            var trimmed = cue
            trimmed.text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            trimmed.end = min(trimmed.end, trimmed.start + longest * 1.5)
            return trimmed.text.isEmpty ? nil : trimmed
        }
    }

    static func split(_ cues: [Cue], timing: ([Cue]) -> [Cue]) -> [Cue] {
        pack(timing(cues.flatMap(explode)))
    }
}
