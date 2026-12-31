import XCTest
@testable import Tuba

final class ImmersionTests: XCTestCase {
    func testParsesSRTVTTAndASS() {
        let srt = "1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>食べた</i>\r\n\r\n2\r\n00:00:04,000 --> 00:00:05,000\r\nはい\r\n"
        XCTAssertEqual(SubtitleFile.parse(Data(srt.utf8), fileExtension: "srt").map(\.text), ["食べた", "はい"])
        let vtt = "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\nねこ\n"
        XCTAssertEqual(SubtitleFile.parse(Data(vtt.utf8), fileExtension: "vtt").first?.end, 2)
        let ass = "[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\an8}一行目\\N二、三\n"
        XCTAssertEqual(SubtitleFile.parse(Data(ass.utf8), fileExtension: "ass").first?.text, "一行目\n二、三")
    }

    func testCoverageMergesAndFindsGaps() {
        var coverage = Coverage()
        coverage.insert(0, 28)
        coverage.insert(28, 55)
        coverage.insert(100, 120)
        XCTAssertEqual(coverage.spans.count, 2)
        XCTAssertEqual(coverage.gap(from: 10, duration: 200), .init(start: 55, end: 100))
        XCTAssertEqual(coverage.gap(from: 110, duration: 200), .init(start: 120, end: 200))
        coverage.insert(55, 100)
        coverage.insert(120, 200)
        XCTAssertNil(coverage.gap(from: 0, duration: 200))
    }

    func testCacheExpiresAfterFourteenDays() {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = SubtitleCache(directory: folder)
        let made = Date(timeIntervalSince1970: 1_000_000)
        cache.save(CachedSubtitles(key: "a", generatedAt: made, cues: [Cue(start: 0, end: 1, text: "あ")], coverage: Coverage()))
        XCTAssertNotNil(cache.load("a", now: made.addingTimeInterval(SubtitleCache.lifetime - 1)))
        cache.purgeExpired(now: made.addingTimeInterval(SubtitleCache.lifetime))
        XCTAssertNil(cache.load("a", now: made))
    }

    func testPauseResumesOnlyWhatTheAppPaused() {
        var pauses = PauseCoordinator()
        XCTAssertTrue(pauses.hold(.lookup, playing: true))
        XCTAssertFalse(pauses.hold(.review, playing: false))
        XCTAssertFalse(pauses.release(.review))
        XCTAssertTrue(pauses.release(.lookup))
        XCTAssertFalse(pauses.hold(.lookup, playing: false))
        XCTAssertFalse(pauses.release(.lookup))
    }

    func testSpeechPlanSkipsSilenceAndCarriesUnfinishedSpeech() {
        let span = { (a: Double, b: Double) in Coverage.Span(start: a, end: b) }
        let quiet = SpeechPlan.make(speech: [], length: 28, atEnd: false, quietCut: 25)
        XCTAssertTrue(quiet.groups.isEmpty)
        XCTAssertEqual(quiet.consumed, 28)
        let split = SpeechPlan.make(speech: [span(1, 3), span(4, 6), span(20, 22)], length: 28, atEnd: false, quietCut: 25)
        XCTAssertEqual(split.groups, [span(1, 6), span(20, 22)])
        let carried = SpeechPlan.make(speech: [span(1, 3), span(20, 28)], length: 28, atEnd: false, quietCut: 25)
        XCTAssertEqual(carried.groups, [span(1, 3)])
        XCTAssertEqual(carried.consumed, 19.9, accuracy: 0.001)
        let masked = SpeechPlan.mask([Float](repeating: 1, count: 100), group: span(0, 10), speech: [span(0, 2), span(5, 10)], rate: 10)
        XCTAssertEqual(masked.reduce(0, +), 70)
        XCTAssertEqual(SpeechPlan.support(start: 0, end: 4, speech: [span(3, 9)]), 0.25)
    }

    @MainActor func testWaitsForAFewLinesOrKnownSilence() {
        var coverage = Coverage()
        coverage.insert(0, 10)
        let lines = (0..<3).map { Cue(start: Double($0) * 2, end: Double($0) * 2 + 1, text: "a") }
        XCTAssertTrue(ImmersionController.isReady(cues: lines, coverage: coverage, position: 0, duration: 600))
        XCTAssertFalse(ImmersionController.isReady(cues: Array(lines.prefix(1)), coverage: coverage, position: 0, duration: 600))
        coverage.insert(10, 40)
        XCTAssertTrue(ImmersionController.isReady(cues: [], coverage: coverage, position: 0, duration: 600))
    }

    func testLongRamblesBecomeShortLines() {
        let text = "えっと今日は朝からずっと雨だったので家で本を読んでいたんですけど途中で眠くなってしまって気がついたらもう夕方でした。それで急いで買い物に行きました。"
        let lines = CueSplitter.split([Cue(start: 0, end: 30, text: text)]) { $0 }
        XCTAssertGreaterThan(lines.count, 3)
        XCTAssertEqual(lines.map(\.text).joined(), text)
        XCTAssertTrue(lines.allSatisfy { $0.end - $0.start <= CueSplitter.longest && $0.text.count <= CueSplitter.widest })
        XCTAssertEqual(lines.last?.text, "それで急いで買い物に行きました。")
    }

    func testPausesKeepLinesApart() {
        let phrases = [Cue(start: 0, end: 1, text: "はい、"), Cue(start: 3, end: 4, text: "そうですね")]
        XCTAssertEqual(CueSplitter.pack(phrases).count, 2)
    }

    @MainActor func testCueIndex() {
        let cues = [Cue(start: 1, end: 2, text: "a"), Cue(start: 3, end: 4, text: "b")]
        XCTAssertNil(ImmersionController.index(in: cues, at: 0.5))
        XCTAssertEqual(ImmersionController.index(in: cues, at: 1.5), 0)
        XCTAssertNil(ImmersionController.index(in: cues, at: 2.5))
        XCTAssertEqual(ImmersionController.index(in: cues, at: 3), 1)
    }

    func testTranslatedAndForeignCaptionTracksAreIgnored() {
        let base = "https://www.youtube.com/api/timedtext?v=abcdefghijk"
        let tracks: [[String: Any]] = [
            ["languageCode": "ja", "baseUrl": base + "&lang=ja"],
            ["languageCode": "ja", "kind": "asr", "baseUrl": base + "&lang=ja&kind=asr"],
            ["languageCode": "ja", "baseUrl": base + "&lang=en&tlang=ja"],
            ["languageCode": "en", "baseUrl": base + "&lang=en"]
        ]
        let found = YouTubeCaptions.parseTracks(["captions": ["captionTracks": tracks]], userAgent: "test")
        XCTAssertEqual(found.map(\.automatic), [false, true])
    }

    func testSegmenterDropsSilenceAndLoops() {
        let loud = [Float](repeating: 0.2, count: 16_000 * 4)
        let segment = { (start: Double) in TranscribedSegment(start: start, end: start + 1, text: "はい", silenceProbability: 0) }
        let cues = SpeechSegmenter.cues([segment(0), segment(1), segment(2)], offset: 10, length: 4, samples: loud)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues.first?.start, 10)
        XCTAssertTrue(SpeechSegmenter.isSilent([Float](repeating: 0, count: 32_000)))
    }
}
