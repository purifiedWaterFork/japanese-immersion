import Foundation

/// Decides which parts of a decoded window reach the recognizer. Silence never
/// does, because Whisper invents words when it is given long quiet audio.
struct SpeechPlan: Equatable {
    /// Stretches to transcribe, in seconds from the start of the window.
    var groups: [Coverage.Span]
    /// Seconds of the window this plan accounts for. The next window starts here.
    var consumed: Double

    /// A pause this long splits one recognizer call into two.
    static let splitGap = 5.0

    static func make(speech: [Coverage.Span], length: Double, atEnd: Bool, quietCut: Double) -> SpeechPlan {
        var regions = speech.filter { $0.end > $0.start }
        var consumed = length
        if !atEnd, let last = regions.last, last.end > length - 0.3 {
            // Speech runs past the window: leave the unfinished sentence for the next one.
            if last.start > 5 {
                regions.removeLast()
                consumed = last.start - 0.1
            } else {
                consumed = quietCut
                regions = regions.compactMap { region in
                    region.start < quietCut ? Coverage.Span(start: region.start, end: min(region.end, quietCut)) : nil
                }
            }
        }
        var groups: [Coverage.Span] = []
        for region in regions {
            if let previous = groups.last, region.start - previous.end < splitGap {
                groups[groups.count - 1].end = region.end
            } else {
                groups.append(region)
            }
        }
        return SpeechPlan(groups: groups, consumed: max(consumed, min(length, 1)))
    }

    /// Silences the pauses inside a group so noise there cannot be read as words.
    static func mask(_ samples: [Float], group: Coverage.Span, speech: [Coverage.Span], rate: Double) -> [Float] {
        let first = max(0, Int(group.start * rate))
        let last = min(samples.count, Int(group.end * rate))
        guard last > first else { return [] }
        var output = [Float](repeating: 0, count: last - first)
        for region in speech {
            let from = max(first, Int(region.start * rate))
            let to = min(last, Int(region.end * rate))
            if to > from { output.replaceSubrange((from - first)..<(to - first), with: samples[from..<to]) }
        }
        return output
    }

    /// Fraction of a cue that overlaps detected speech.
    static func support(start: Double, end: Double, speech: [Coverage.Span]) -> Double {
        guard end > start else { return 0 }
        let overlap = speech.reduce(0.0) { $0 + max(0, min(end, $1.end) - max(start, $1.start)) }
        return overlap / (end - start)
    }
}
