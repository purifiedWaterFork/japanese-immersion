@preconcurrency import AVFoundation
import CoreImage
import Observation
import UIKit

enum SubtitlePreference: String, CaseIterable, Identifiable {
    case automatic, generated, youtubeAutomatic, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .automatic: "Human captions, else generate"
        case .generated: "Generate on device"
        case .youtubeAutomatic: "YouTube auto captions"
        case .off: "Off"
        }
    }
}

enum SubtitleVisibility: String, CaseIterable, Identifiable {
    case visible, hidden, onDemand
    var id: String { rawValue }
    var label: String {
        switch self {
        case .visible: "Visible"
        case .hidden: "Hidden"
        case .onDemand: "Reveal on tap"
        }
    }
}

struct ReviewRequest: Identifiable {
    let id = UUID()
    let videoTitle: String
    let audio: URL?
    var start: Double
    var end: Double
    var frameTime: Double
    var sentence: String
}

struct WordLookup: Identifiable, Equatable {
    let id = UUID()
    let cue: Cue
    let offset: Int
}

@MainActor @Observable
final class ImmersionController {
    let playback: Playback
    let models = ModelStore()

    private(set) var cues: [Cue] = []
    private(set) var currentIndex: Int?
    private(set) var status: String?
    private(set) var sourceLabel = ""
    var lookup: WordLookup?
    var review: ReviewRequest?

    var preference = SubtitlePreference(rawValue: UserDefaults.standard.string(forKey: "immersion.preference") ?? "") ?? .automatic {
        didSet {
            UserDefaults.standard.set(preference.rawValue, forKey: "immersion.preference")
            if preference != oldValue { reload() }
        }
    }
    var visibility = SubtitleVisibility(rawValue: UserDefaults.standard.string(forKey: "immersion.visibility") ?? "") ?? .visible {
        didSet { UserDefaults.standard.set(visibility.rawValue, forKey: "immersion.visibility") }
    }
    var style = SubtitleStyle.stored() {
        didSet { style.store() }
    }
    var reviewBeforeMining = UserDefaults.standard.bool(forKey: "immersion.review") {
        didSet { UserDefaults.standard.set(reviewBeforeMining, forKey: "immersion.review") }
    }
    var padding = UserDefaults.standard.object(forKey: "immersion.padding") as? Double ?? 0.25 {
        didSet { UserDefaults.standard.set(padding, forKey: "immersion.padding") }
    }
    var autoPause = UserDefaults.standard.bool(forKey: "immersion.autoPause") {
        didSet { UserDefaults.standard.set(autoPause, forKey: "immersion.autoPause") }
    }
    var waitForSubtitles = UserDefaults.standard.object(forKey: "immersion.wait") as? Bool ?? true {
        didSet { UserDefaults.standard.set(waitForSubtitles, forKey: "immersion.wait") }
    }
    var generateWholeVideo = UserDefaults.standard.bool(forKey: "immersion.whole") {
        didSet { UserDefaults.standard.set(generateWholeVideo, forKey: "immersion.whole") }
    }
    var revealed = false
    /// Seconds of audio transcribed per second of work, for this session.
    private(set) var speed: Double?
    @ObservationIgnored private var audioSeconds = 0.0
    @ObservationIgnored private var workSeconds = 0.0
    @ObservationIgnored private let aligner = KitsuneAligner()
    /// Set when the user presses play instead of waiting for subtitles.
    @ObservationIgnored private var skippedWaiting = false

    @ObservationIgnored let cache = SubtitleCache()
    @ObservationIgnored let audio = MediaAudio()
    @ObservationIgnored private let transcriber = Transcriber()
    @ObservationIgnored private var pauses = PauseCoordinator()
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var abort: AbortFlag?
    @ObservationIgnored private var working: Coverage.Span?
    @ObservationIgnored private var entry: CachedSubtitles?
    @ObservationIgnored private var clip: Clip?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private weak var videoItem: AVPlayerItem?
    @ObservationIgnored private var stopAt: Double?
    @ObservationIgnored private var lastAutoPause: UUID?
    @ObservationIgnored private var active = true
    @ObservationIgnored private var reviewContinuation: CheckedContinuation<ReviewRequest?, Never>?

    /// Seconds of subtitles kept ready ahead of the playhead.
    private static let ahead = 180.0

    init(playback: Playback) {
        self.playback = playback
        let cache = cache
        Task.detached(priority: .utility) { cache.purgeExpired() }
        MediaAudio.removeLeftovers()
        observer = playback.player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { @Sendable [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated { self?.tick(seconds) }
        }
        let center = NotificationCenter.default
        // iOS does not allow GPU work in the background.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated { self?.setActive(false) }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated { self?.setActive(true) }
        })
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.job == nil else { return }
                self.transcriber.unload()
            }
        })
    }

    var current: Cue? { currentIndex.flatMap { cues.indices.contains($0) ? cues[$0] : nil } }

    // MARK: Video lifecycle

    func videoChanged() {
        let next = playback.current
        guard next?.id != clip?.id else { return }
        stopJob()
        finishReview(nil)
        lookup = nil
        pauses.reset()
        clip = next
        cues = []
        entry = nil
        currentIndex = nil
        stopAt = nil
        lastAutoPause = nil
        skippedWaiting = false
        status = nil
        sourceLabel = ""
        let keep = next?.id
        Task { await audio.discard(except: keep) }
        if next != nil { start() }
    }

    /// Re-reads the chosen source for the current video.
    func reload() {
        guard clip != nil else { return }
        stopJob()
        cues = []
        entry = nil
        currentIndex = nil
        status = nil
        sourceLabel = ""
        start()
    }

    /// Discards generated subtitles for this video and transcribes again.
    func regenerate() {
        guard let clip, let model = models.selected else { return }
        stopJob()
        cache.remove(SubtitleCache.key(media: clip.id, model: model.lastPathComponent))
        if preference != .generated { preference = .generated } else { reload() }
    }

    private func start() {
        guard let clip, preference != .off, !playback.isLive, clip != .sample else {
            release(.waiting)
            return
        }
        if waitForSubtitles && !skippedWaiting { hold(.waiting) }
        let preference = preference
        job = Task { [weak self] in
            await self?.load(clip, preference: preference)
        }
    }

    private func load(_ clip: Clip, preference: SubtitlePreference) async {
        let isLocal = clip.id.hasPrefix("local:")
        if preference == .automatic && isLocal {
            let imported = LocalVideos.shared.subtitles(for: clip.id)
            if !imported.isEmpty { return show(imported, label: "Imported subtitles") }
        }
        if !isLocal && preference != .generated {
            status = "Looking for Japanese captions…"
            do {
                let tracks = try await YouTubeCaptions.tracks(videoID: clip.id)
                let wanted = preference == .youtubeAutomatic
                if let track = tracks.first(where: { $0.automatic == wanted }) {
                    let found = try await YouTubeCaptions.cues(track)
                    if Task.isCancelled { return }
                    if !found.isEmpty { return show(found, label: wanted ? "YouTube auto captions" : "Japanese captions") }
                }
            } catch {
                if Task.isCancelled { return }
            }
            if preference == .youtubeAutomatic { return fail("No Japanese auto captions for this video.") }
        }
        if Task.isCancelled { return }
        await generate(clip)
    }

    private func show(_ found: [Cue], label: String) {
        cues = found
        sourceLabel = label
        status = nil
        release(.waiting)
    }

    private func fail(_ message: String) {
        status = message
        release(.waiting)
    }

    // MARK: Generation

    private func generate(_ clip: Clip) async {
        guard let model = models.selected else { return fail("Download a speech model in Immersion settings.") }
        let key = SubtitleCache.key(media: clip.id, model: model.lastPathComponent)
        var state = cache.load(key) ?? CachedSubtitles(key: key, generatedAt: Date(), cues: [], coverage: Coverage())
        entry = state
        cues = state.cues
        sourceLabel = "Generated on device"
        transcriber.preload(model)
        do {
            status = "Fetching audio…"
            let local = clip.id.hasPrefix("local:") ? LocalVideos.shared.url(for: clip.id) : playback.library.downloads.file(for: clip.id)
            let file = try await audio.file(for: clip, local: local)
            let duration = try await MediaAudio.duration(of: file)
            var position = playback.elapsed
            while !Task.isCancelled {
                let thermal = ProcessInfo.processInfo.thermalState
                let now = playback.player.currentTime().seconds
                if now.isFinite { position = playback.seekTarget ?? now }
                releaseWhenReady(state.coverage, position: position, duration: duration)
                let gap = state.coverage.gap(from: position, duration: duration)
                    ?? (generateWholeVideo ? state.coverage.gap(from: 0, duration: duration) : nil)
                guard let gap else {
                    status = nil
                    release(.waiting)
                    if state.coverage.gap(from: 0, duration: duration) == nil { return }
                    try await Task.sleep(for: .seconds(2))
                    continue
                }
                let farAhead = !generateWholeVideo && gap.start > position + Self.ahead
                if !active || farAhead || thermal == .critical {
                    status = thermal == .critical ? "Paused: device is too hot" : nil
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                if thermal == .serious { try await Task.sleep(for: .seconds(3)) }
                if state.cues.isEmpty { status = "Generating subtitles…" }

                // After a seek, start slightly early so the current sentence is whole.
                let resumesCoverage = state.coverage.spans.contains { abs($0.end - gap.start) < 0.1 }
                let from = resumesCoverage ? gap.start : max(0, gap.start - 2)
                let to = min(gap.end, from + SpeechSegmenter.window)
                let samples = try await MediaAudio.samples(from: file, start: from, end: to)
                let window = Double(samples.count) / SpeechSegmenter.rate
                let atEnd = to >= gap.end - 0.5
                let started = Date()
                let detected = await transcriber.speech(in: samples)
                // Without the detector, fall back to skipping only true silence.
                let speech = detected ?? (SpeechSegmenter.isSilent(samples) ? [] : [Coverage.Span(start: 0, end: window)])
                let quiet = Double(SpeechSegmenter.cut(samples)) / SpeechSegmenter.rate
                let plan = SpeechPlan.make(speech: speech, length: window, atEnd: atEnd, quietCut: quiet)
                var found: [Cue] = []
                if !plan.groups.isEmpty {
                    let flag = AbortFlag()
                    abort = flag
                    working = Coverage.Span(start: from, end: from + plan.consumed)
                    do {
                        for group in plan.groups {
                            let piece = SpeechPlan.mask(samples, group: group, speech: speech, rate: SpeechSegmenter.rate)
                            if piece.count < Int(SpeechSegmenter.rate * 0.2) { continue }
                            let segments = try await transcriber.transcribe(piece, model: model, abort: flag)
                            let length = Double(piece.count) / SpeechSegmenter.rate
                            var cues = SpeechSegmenter.cues(segments, offset: from + group.start, length: length, samples: piece)
                            cues.removeAll {
                                SpeechPlan.support(start: $0.start - from, end: $0.end - from, speech: speech) < 0.25
                            }
                            // Whisper's timestamps drift; Kitsune hears where each word really is.
                            var tokens: [TimedToken] = []
                            if KitsuneAligner.isAvailable && !cues.isEmpty {
                                let first = Int(group.start * SpeechSegmenter.rate)
                                let original = Array(samples[first..<min(samples.count, first + piece.count)])
                                tokens = (try? await aligner.tokens(in: original)) ?? []
                            }
                            found += CueSplitter.split(cues) {
                                tokens.isEmpty ? $0 : SubtitleAligner.align($0, to: tokens, offset: from + group.start)
                            }
                        }
                    } catch is CancellationError {
                        working = nil
                        continue
                    }
                    working = nil
                }
                if Task.isCancelled { return }
                measure(audio: plan.consumed, work: Date().timeIntervalSince(started))
                // A short or empty decode must still advance, or the same gap repeats forever.
                let end = max(from + plan.consumed, gap.start + 1)
                let fresh = found.filter { cue in
                    let middle = (cue.start + cue.end) / 2
                    return !state.coverage.spans.contains { middle >= $0.start && middle < $0.end }
                }
                state.coverage.insert(from, min(end, duration))
                // Keep edits made while this chunk was running.
                state.cues = (entry?.cues ?? state.cues) + fresh
                state.cues.sort { $0.start < $1.start }
                entry = state
                cues = state.cues
                cache.save(state)
                status = nil
            }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { fail(error.localizedDescription) }
        }
    }

    /// Playback starts once a couple of lines are ready, or the stretch ahead is known to be silent.
    static func isReady(cues: [Cue], coverage: Coverage, position: Double, duration: Double) -> Bool {
        guard let span = coverage.spans.first(where: { $0.start <= position + 0.5 && $0.end > position }) else {
            return position >= duration - 0.5
        }
        let lines = cues.count { $0.end > position && $0.start < span.end }
        return lines >= 3 || span.end - position >= 30 || span.end >= duration - 0.5
    }

    private func releaseWhenReady(_ coverage: Coverage, position: Double, duration: Double) {
        if pauses.holds(.waiting), Self.isReady(cues: cues, coverage: coverage, position: position, duration: duration) {
            release(.waiting)
        }
    }

    private func measure(audio: Double, work: Double) {
        audioSeconds += audio
        workSeconds += work
        if workSeconds > 0.5 { speed = audioSeconds / workSeconds }
    }

    private func stopJob() {
        job?.cancel()
        job = nil
        abort?.set()
        abort = nil
        working = nil
    }

    private func setActive(_ value: Bool) {
        active = value
        if value {
            let cache = cache
            Task.detached(priority: .utility) { cache.purgeExpired() }
        } else {
            abort?.set()
        }
    }

    // MARK: Playback position

    private func tick(_ time: Double) {
        guard time.isFinite else { return }
        if pauses.holds(.waiting) && playback.wantsPlayback {
            // Play was pressed while waiting: respect it for the rest of this video.
            pauses.drop(.waiting)
            skippedWaiting = true
        } else if waitForSubtitles && !skippedWaiting && playback.wantsPlayback && job != nil,
                  let coverage = entry?.coverage, sourceLabel == "Generated on device",
                  playback.duration - time > 1, !coverage.spans.contains(where: { time >= $0.start - 0.5 && time < $0.end }) {
            // Seeked, or caught up with generation.
            hold(.waiting)
        }
        // A seek far from the chunk being transcribed makes that work stale.
        if let working, time < working.start - 5 || time > working.end + 30,
           entry?.coverage.gap(from: time, duration: .greatestFiniteMagnitude)?.start == time {
            abort?.set()
        }
        let index = Self.index(in: cues, at: time)
        if index != currentIndex {
            currentIndex = index
            revealed = false
        }
        if let stop = stopAt, time >= stop {
            stopAt = nil
            playback.pause()
        } else if autoPause, playback.wantsPlayback, let cue = current, cue.end - time < 0.15, lastAutoPause != cue.id {
            lastAutoPause = cue.id
            playback.pause()
        }
    }

    static func index(in cues: [Cue], at time: Double) -> Int? {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        guard low > 0, time < cues[low - 1].end else { return nil }
        return low - 1
    }

    private func attachVideoOutput() {
        guard let item = playback.player.currentItem, item !== videoItem else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        videoOutput = output
        videoItem = item
    }

    // MARK: Navigation

    func seek(to cue: Cue) {
        stopAt = nil
        lastAutoPause = nil
        playback.seek(cue.start + 0.01)
    }

    func step(_ direction: Int) {
        guard !cues.isEmpty else { return }
        let time = playback.player.currentTime().seconds
        let target: Cue?
        if direction > 0 { target = cues.first { $0.start > time + 0.05 } }
        else { target = cues.last { $0.start < (current?.start ?? time) - 0.05 } }
        if let target { seek(to: target) }
    }

    func replay(thenPause: Bool) {
        let time = playback.player.currentTime().seconds
        guard let cue = current ?? cues.last(where: { $0.start <= time }) else { return }
        seek(to: cue)
        lastAutoPause = thenPause ? nil : cue.id
        stopAt = thenPause ? cue.end : nil
        playback.resume()
    }

    func edit(_ id: UUID, text: String) {
        guard let position = cues.firstIndex(where: { $0.id == id }) else { return }
        cues[position].text = text
        if var state = entry {
            state.cues = cues
            entry = state
            cache.save(state)
        }
    }

    // MARK: Study pauses

    private func hold(_ reason: PauseCoordinator.Reason) {
        if pauses.hold(reason, playing: playback.wantsPlayback) { playback.pause() }
    }

    private func release(_ reason: PauseCoordinator.Reason) {
        if pauses.release(reason) { playback.resume() }
    }

    func open(_ cue: Cue, offset: Int) {
        attachVideoOutput()
        hold(.lookup)
        stopAt = nil
        lookup = WordLookup(cue: cue, offset: offset)
    }

    func closeLookup() {
        lookup = nil
        release(.lookup)
    }

    // MARK: Mining

    func miningContext(for cue: Cue) async -> MiningContext {
        guard let clip = playback.current else {
            return MiningContext(sentence: cue.text, videoTitle: "", sourceURL: "", start: cue.start, end: cue.end, screenshot: nil, sentenceAudio: nil)
        }
        let local = clip.id.hasPrefix("local:") ? LocalVideos.shared.url(for: clip.id) : playback.library.downloads.file(for: clip.id)
        let file = try? await audio.file(for: clip, local: local)
        // Caption and older timings are re-checked against the audio before clipping.
        var timed = cue
        if let file, KitsuneAligner.isAvailable { timed = await retimed(cue, audio: file) }
        var request = ReviewRequest(videoTitle: clip.title, audio: file,
                                    start: max(0, timed.start - padding), end: timed.end + padding,
                                    frameTime: playback.player.currentTime().seconds, sentence: cue.text)
        var frame = currentFrame()
        if reviewBeforeMining {
            hold(.review)
            let edited = await withCheckedContinuation { continuation in
                reviewContinuation?.resume(returning: nil)
                reviewContinuation = continuation
                review = request
            }
            release(.review)
            if let edited {
                if abs(edited.frameTime - request.frameTime) > 0.05 { frame = await self.frame(at: edited.frameTime) }
                request = edited
            }
        }
        if frame == nil { frame = await self.frame(at: request.frameTime) }
        var clipped: URL?
        if let file { clipped = try? await MediaAudio.export(from: file, start: request.start, end: request.end) }
        var link = ""
        if Clip.valid(clip.id) { link = "https://youtu.be/\(clip.id)?t=\(Int(cue.start))" }
        return MiningContext(sentence: request.sentence, videoTitle: clip.title, sourceURL: link,
                             start: request.start, end: request.end,
                             screenshot: frame?.jpegData(compressionQuality: 0.8), sentenceAudio: clipped)
    }

    private func retimed(_ cue: Cue, audio file: URL) async -> Cue {
        let from = max(0, cue.start - 3)
        let to = min(cue.end + 3, from + 30)
        guard let samples = try? await MediaAudio.samples(from: file, start: from, end: to),
              let tokens = try? await aligner.tokens(in: samples) else { return cue }
        return SubtitleAligner.align([cue], to: tokens, offset: from).first ?? cue
    }

    func finishReview(_ result: ReviewRequest?) {
        review = nil
        reviewContinuation?.resume(returning: result)
        reviewContinuation = nil
    }

    private func currentFrame() -> UIImage? {
        guard let videoOutput, let item = playback.player.currentItem, item === videoItem,
              let buffer = videoOutput.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let result = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: result)
    }

    func frame(at time: Double) async -> UIImage? {
        guard let clip = playback.current, time.isFinite else { return nil }
        var source = clip.id.hasPrefix("local:") ? LocalVideos.shared.url(for: clip.id) : playback.library.downloads.file(for: clip.id)
        if source == nil { source = await playback.scrubVideoSource(for: clip.id) }
        guard let source else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        let image = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image
        return image.map { UIImage(cgImage: $0) }
    }
}
