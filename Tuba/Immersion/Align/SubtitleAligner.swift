import Foundation

/// Replaces cue times with acoustic ones by matching cue text against timed
/// tokens with an edit-distance alignment (the approach of SubThx/SubPlz).
enum SubtitleAligner {
    /// How far a cue's original time may be from the sound it describes.
    private static let drift = 6.0

    private struct Symbol {
        let character: Character
        let time: Double
    }

    private static let folded: [Character: Character] = [
        "は": "わ", "お": "を", "へ": "え",
        "ぁ": "あ", "ぃ": "い", "ぅ": "う", "ぇ": "え", "ぉ": "を",
        "一": "1", "二": "2", "三": "3", "四": "4", "五": "5",
        "六": "6", "七": "7", "八": "8", "九": "9", "〇": "0", "零": "0"
    ]

    /// Width, case, kana and number folding; punctuation and long marks are dropped.
    static func normalize(_ text: String) -> [Character] {
        var result: [Character] = []
        for scalar in text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
            var value = scalar
            if (0x30A1...0x30F6).contains(scalar.value), let kana = Unicode.Scalar(scalar.value - 0x60) { value = kana }
            if value == "ー" || value == "ｰ" { continue }
            let character = Character(value)
            guard character.isLetter || character.isNumber else { continue }
            result.append(folded[character] ?? character)
        }
        return result
    }

    /// Cue times are absolute; `offset` is the absolute time of the audio's first sample.
    /// `cues` must be in playback order.
    static func align(_ cues: [Cue], to tokens: [TimedToken], offset: Double) -> [Cue] {
        var heard: [Symbol] = []
        var spans: [(start: Double, end: Double)] = []
        var owner: [Int] = []
        for token in tokens {
            let characters = normalize(token.text)
            if characters.isEmpty { continue }
            for character in characters {
                heard.append(Symbol(character: character, time: offset + token.start))
                owner.append(spans.count)
            }
            spans.append((offset + token.start, offset + token.end))
        }
        guard let last = spans.last else { return cues }

        var written: [Symbol] = []
        var ranges: [Range<Int>] = []
        for cue in cues {
            let start = written.count
            if cue.end > offset - drift / 2 && cue.start < last.end + drift / 2 {
                let characters = normalize(cue.text)
                for (i, character) in characters.enumerated() {
                    let time = cue.start + (cue.end - cue.start) * Double(i) / Double(characters.count)
                    written.append(Symbol(character: character, time: time))
                }
            }
            ranges.append(start..<written.count)
        }
        guard !written.isEmpty else { return cues }
        let partner = pair(written, heard)

        // Token range covered by each reliably matched cue.
        struct Match {
            var first: Int
            var last: Int
            var missingStart: Int
            var missingEnd: Int
        }
        var matches = [Match?](repeating: nil, count: cues.count)
        for (index, range) in ranges.enumerated() where !range.isEmpty {
            var exact = range.compactMap { i -> (i: Int, j: Int)? in
                guard let j = partner[i], written[i].character == heard[j].character else { return nil }
                return (i, j)
            }
            if exact.isEmpty { continue }
            // Drop strays matched far from the rest of the sentence.
            let median = heard[exact[exact.count / 2].j].time
            let reach = max(2, Double(range.count) * 0.3)
            exact.removeAll { abs(heard[$0.j].time - median) > reach }
            guard let first = exact.first, let tail = exact.last,
                  exact.count >= min(2, range.count),
                  Double(exact.count) >= 0.4 * Double(range.count) else { continue }
            var low = first.j, high = tail.j
            var lead = first.i - range.lowerBound
            var trail = range.upperBound - 1 - tail.i
            // Substituted characters right beside the match belong to this cue.
            for i in range.lowerBound..<first.i {
                if let j = partner[i], heard[first.j].time - heard[j].time < 0.5 + 0.2 * Double(first.i - i) {
                    low = min(low, j)
                    lead = i - range.lowerBound
                    break
                }
            }
            for i in stride(from: range.upperBound - 1, to: tail.i, by: -1) {
                if let j = partner[i], heard[j].time - heard[tail.j].time < 0.5 + 0.2 * Double(i - tail.i) {
                    high = max(high, j)
                    trail = range.upperBound - 1 - i
                    break
                }
            }
            matches[index] = Match(first: owner[low], last: owner[high], missingStart: lead, missingEnd: trail)
        }

        // Unclaimed tokens (e.g. kana read for kanji) go to the cue still missing text,
        // splitting two neighbours at the longest pause.
        let matched = cues.indices.filter { matches[$0] != nil }
        for (position, index) in matched.enumerated() {
            guard var match = matches[index] else { continue }
            let previous = position > 0 ? matches[matched[position - 1]]?.last : nil
            if match.missingStart > 0 {
                var limit = match.missingStart + 1
                while limit > 0, match.first > (previous.map { $0 + 1 } ?? 0),
                      spans[match.first].start - spans[match.first - 1].end < 0.4 {
                    match.first -= 1
                    limit -= 1
                }
            }
            if match.missingEnd > 0 {
                let following = position + 1 < matched.count ? matches[matched[position + 1]] : nil
                let ceiling = following.map { $0.first - 1 } ?? spans.count - 1
                var limit = match.missingEnd + 1
                while limit > 0, match.last < ceiling,
                      spans[match.last + 1].start - spans[match.last].end < 0.4 {
                    match.last += 1
                    limit -= 1
                }
            }
            matches[index] = match
        }

        var result = cues
        var aligned = [Bool](repeating: false, count: cues.count)
        for index in matched {
            guard let match = matches[index] else { continue }
            let start = max(0, spans[match.first].start - 0.05)
            let end = spans[match.last].end + 0.1
            if end > start {
                result[index].start = start
                result[index].end = end
                aligned[index] = true
            }
        }
        separate(&result, aligned: aligned)
        return result
    }

    /// Edit-distance pairing. Heard symbols before and after the text are free,
    /// and symbols only match when their times are plausibly the same moment.
    private static func pair(_ written: [Symbol], _ heard: [Symbol]) -> [Int?] {
        let rows = written.count + 1, columns = heard.count + 1
        var cost = [Int](repeating: 0, count: rows * columns)
        for i in 1..<rows { cost[i * columns] = i * 2 }
        func price(_ i: Int, _ j: Int) -> Int {
            if abs(written[i].time - heard[j].time) > drift { return 5 }
            return written[i].character == heard[j].character ? 0 : 3
        }
        for i in 1..<rows {
            for j in 1..<columns {
                cost[i * columns + j] = min(cost[(i - 1) * columns + j - 1] + price(i - 1, j - 1),
                                            cost[(i - 1) * columns + j] + 2,
                                            cost[i * columns + j - 1] + 2)
            }
        }
        var partner = [Int?](repeating: nil, count: written.count)
        var i = rows - 1
        var j = (0..<columns).min { cost[i * columns + $0] < cost[i * columns + $1] } ?? columns - 1
        while i > 0 && j > 0 {
            let here = cost[i * columns + j]
            if here == cost[(i - 1) * columns + j - 1] + price(i - 1, j - 1) {
                if price(i - 1, j - 1) < 5 { partner[i - 1] = j - 1 }
                i -= 1
                j -= 1
            } else if here == cost[(i - 1) * columns + j] + 2 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return partner
    }

    /// No overlaps and no empty cues. Acoustic times win over original ones.
    private static func separate(_ cues: inout [Cue], aligned: [Bool]) {
        let shortest = 0.1
        for i in cues.indices {
            if cues[i].end - cues[i].start < shortest { cues[i].end = cues[i].start + shortest }
            guard i > 0, cues[i].start < cues[i - 1].end else { continue }
            if aligned[i] && !aligned[i - 1] {
                let floor = i > 1 ? cues[i - 2].end : 0
                let length = min(1, cues[i - 1].end - cues[i - 1].start)
                cues[i - 1].end = max(floor + shortest, cues[i].start)
                if cues[i - 1].end - cues[i - 1].start < shortest {
                    cues[i - 1].start = max(floor, cues[i - 1].end - length)
                }
            } else if aligned[i] && cues[i].start - cues[i - 1].start >= shortest {
                cues[i - 1].end = cues[i].start
            }
            if cues[i].start < cues[i - 1].end {
                cues[i].start = cues[i - 1].end
                cues[i].end = max(cues[i].end, cues[i].start + shortest)
            }
        }
    }
}
