import XCTest
@testable import Tuba

final class AlignmentTests: XCTestCase {
    /// Kitsune's actual output for "今日はいい天気ですね。一緒に公園へ散歩に行きませんか。"
    /// spoken by a Japanese speech synthesiser (ONNX Runtime, int8 model).
    private let heard: [TimedToken] = [
        ("きょう", 1.20), ("は", 1.44), ("いい", 1.68), ("天", 1.92), ("気", 2.16), ("ですね", 2.48),
        ("一緒に", 5.52), ("公", 5.92), ("園", 6.16), ("へ", 6.40), ("散", 6.64), ("歩", 6.88),
        ("に", 7.04), ("行", 7.20), ("き", 7.36), ("ません", 7.52), ("か", 7.76)
    ].map { TimedToken(text: $0.0, start: $0.1, end: $0.1 + 0.08) }

    private let first = "今日はいい天気ですね。"
    private let second = "一緒に公園へ散歩に行きませんか。"

    private func check(_ cues: [Cue], offset: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(cues[0].start, offset + 1.15, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(cues[0].end, offset + 2.66, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(cues[1].start, offset + 5.47, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(cues[1].end, offset + 7.94, accuracy: 0.01, file: file, line: line)
    }

    func testMovesCuesOntoTheSpokenTimes() {
        let cues = [Cue(start: 100, end: 104, text: first), Cue(start: 104, end: 108, text: second)]
        let result = SubtitleAligner.align(cues, to: heard, offset: 100)
        check(result, offset: 100)
        XCTAssertEqual(result.map(\.id), cues.map(\.id))
        XCTAssertEqual(result.map(\.text), cues.map(\.text))
    }

    func testCorrectsCaptionsThatRunLate() {
        let cues = [Cue(start: 3, end: 4.5, text: first), Cue(start: 7.5, end: 10, text: second)]
        check(SubtitleAligner.align(cues, to: heard, offset: 0), offset: 0)
    }

    func testKeepsTimesOfUnmatchedAndDistantCues() {
        let cues = [Cue(start: 1, end: 3, text: "全然違う話"), Cue(start: 60, end: 62, text: first)]
        XCTAssertEqual(SubtitleAligner.align(cues, to: heard, offset: 0), cues)
    }

    func testNeverOverlapsOrEmptiesCues() {
        let cues = [Cue(start: 0, end: 6, text: "（音楽）"), Cue(start: 1, end: 2, text: first),
                    Cue(start: 2, end: 9, text: "ざわざわ"), Cue(start: 3, end: 8, text: second)]
        let result = SubtitleAligner.align(cues, to: heard, offset: 0)
        for cue in result { XCTAssertGreaterThan(cue.end, cue.start) }
        for (earlier, later) in zip(result, result.dropFirst()) {
            XCTAssertLessThanOrEqual(earlier.end, later.start + 0.0001)
        }
    }

    func testNormalizesWidthKanaAndPunctuation() {
        XCTAssertEqual(String(SubtitleAligner.normalize("コーヒー！　ＡＢＣ、は")), "こひabcわ")
    }

    func testCTCDecodingGroupsRepeatsAndSkipsSpecials() {
        let vocabulary = [1: "。", 2: "\u{2581}", 5: "ね", 6: "こ"]
        let tokens = KitsuneAligner.decode([9, 5, 5, 9, 5, 2, 6, 1], vocabulary: vocabulary)
        XCTAssertEqual(tokens.map(\.text), ["ね", "ね", "こ"])
        XCTAssertEqual(tokens[0].start, 0.08, accuracy: 0.001)
        XCTAssertEqual(tokens[0].end, 0.24, accuracy: 0.001)
    }

    func testSnapsTokensToTheSoundedPart() {
        var samples = [Float](repeating: 0, count: 48_000)
        for i in 16_000..<32_000 { samples[i] = i % 2 == 0 ? 0.3 : -0.3 }
        let tokens = [TimedToken(text: "あ", start: 0.64, end: 0.72), TimedToken(text: "い", start: 1.6, end: 1.68)]
        let result = KitsuneAligner.refine(tokens, samples: samples)
        XCTAssertEqual(result[0].start, 1.0, accuracy: 0.03)
        XCTAssertEqual(result[1].start, 1.6, accuracy: 0.001)
        XCTAssertEqual(result[1].end, 2.0, accuracy: 0.03)
    }

    /// Reference values from the NumPy port of the NeMo preprocessor.
    func testFeaturesMatchTheReference() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "nemo80_fbanks.npy", withExtension: nil, subdirectory: "Kitsune"))
        let mel = try XCTUnwrap(NemoMel(npy: try Data(contentsOf: url)))
        let tone: [Float] = (0..<1600).map { n in
            let low = 0.5 * sin(2 * Double.pi * 440 * Double(n) / 16_000)
            let high = n % 400 < 200 ? 0.1 * sin(2 * Double.pi * 3000 * Double(n) / 16_000) : 0
            return Float(low + high)
        }
        let features = mel.features(tone)
        XCTAssertEqual(features.valid, 10)
        XCTAssertEqual(features.frames, 11)
        let expected: [(Int, Int, Float)] = [(0, 0, 2.27396), (10, 3, 0.32374), (20, 5, -0.28678),
                                             (40, 7, -1.09296), (79, 9, 0.06283), (13, 9, -0.19014)]
        for (bin, frame, value) in expected {
            XCTAssertEqual(features.values[bin * features.frames + frame], value, accuracy: 0.003)
        }
    }

    func testBundledModelRuns() async throws {
        XCTAssertTrue(KitsuneAligner.isAvailable)
        let silence = [Float](repeating: 0, count: 32_000)
        let tokens = try await KitsuneAligner().tokens(in: silence)
        XCTAssertLessThan(tokens.count, 4)
    }
}
