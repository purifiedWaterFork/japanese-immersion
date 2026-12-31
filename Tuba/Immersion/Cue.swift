import Foundation

struct Cue: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
}

enum SubtitleFile {
    static func parse(_ data: Data, fileExtension: String) -> [Cue] {
        guard let raw = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16)
                ?? String(data: data, encoding: .shiftJIS) else { return [] }
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let cues = ["ass", "ssa"].contains(fileExtension.lowercased()) ? parseASS(text) : parseBlocks(text)
        return cues.sorted { $0.start < $1.start }
    }

    // SRT and WebVTT share the "start --> end" block layout.
    private static func parseBlocks(_ text: String) -> [Cue] {
        text.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let sides = lines[timing].components(separatedBy: "-->")
            guard sides.count == 2,
                  let start = seconds(sides[0]),
                  let end = seconds(sides[1].split(separator: " ").first.map(String.init) ?? ""),
                  end > start else { return nil }
            let body = clean(lines[(timing + 1)...].joined(separator: "\n"))
            return body.isEmpty ? nil : Cue(start: start, end: end, text: body)
        }
    }

    private static func parseASS(_ text: String) -> [Cue] {
        text.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("Dialogue:") else { return nil }
            let fields = line.dropFirst("Dialogue:".count).split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count == 10, let start = seconds(String(fields[1])), let end = seconds(String(fields[2])), end > start else { return nil }
            let body = clean(String(fields[9]).replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n"))
            return body.isEmpty ? nil : Cue(start: start, end: end, text: body)
        }
    }

    private static func seconds(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Time ranges already transcribed, kept sorted and merged.
struct Coverage: Codable, Equatable, Sendable {
    struct Span: Codable, Equatable, Sendable { var start: Double; var end: Double }
    private(set) var spans: [Span] = []

    mutating func insert(_ start: Double, _ end: Double) {
        guard end > start else { return }
        var merged = Span(start: start, end: end)
        var rest: [Span] = []
        for span in spans {
            if span.end < merged.start - 0.05 || span.start > merged.end + 0.05 { rest.append(span) }
            else { merged = Span(start: min(span.start, merged.start), end: max(span.end, merged.end)) }
        }
        rest.append(merged)
        spans = rest.sorted { $0.start < $1.start }
    }

    /// The first untranscribed span at or after `position`.
    func gap(from position: Double, duration: Double) -> Span? {
        var start = max(0, position)
        for span in spans where span.end > start {
            if span.start <= start + 0.05 { start = span.end }
            else { return Span(start: start, end: min(span.start, duration)) }
        }
        return duration - start > 0.3 ? Span(start: start, end: duration) : nil
    }
}
