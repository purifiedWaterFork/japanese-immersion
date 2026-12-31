import Foundation
import os
import whisper

struct TranscribedSegment: Sendable {
    let start: Double
    let end: Double
    let text: String
    let silenceProbability: Float
}

final class AbortFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var isSet: Bool { state.withLock { $0 } }
    func set() { state.withLock { $0 = true } }
}

enum TranscriberError: LocalizedError {
    case load, inference

    var errorDescription: String? {
        switch self {
        case .load: "The speech model couldn’t be loaded. Download it again in Immersion settings."
        case .inference: "Transcription failed."
        }
    }
}

/// Owns one whisper.cpp context. Inference runs on a private serial queue so it
/// never blocks the main thread or Swift's cooperative pool.
final class Transcriber: @unchecked Sendable {
    private let queue = DispatchQueue(label: "immersion.whisper", qos: .userInitiated)
    private var context: OpaquePointer?
    private var loaded: URL?
    private var detector: OpaquePointer?

    deinit {
        if let context { whisper_free(context) }
        if let detector { whisper_vad_free(detector) }
    }

    /// Loads the model ahead of the first chunk, while audio is still downloading.
    func preload(_ model: URL) {
        queue.async { try? self.load(model) }
    }

    /// Stretches of speech in seconds, or nil if the detector is unavailable.
    func speech(in samples: [Float]) async -> [Coverage.Span]? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.detect(samples)) }
        }
    }

    private func detect(_ samples: [Float]) -> [Coverage.Span]? {
        if detector == nil, let path = Bundle.main.path(forResource: "ggml-silero", ofType: "bin") {
            var settings = whisper_vad_default_context_params()
            settings.use_gpu = false
            detector = whisper_vad_init_from_file_with_params(path, settings)
        }
        guard let detector else { return nil }
        var parameters = whisper_vad_default_params()
        parameters.threshold = 0.45
        parameters.min_speech_duration_ms = 200
        parameters.min_silence_duration_ms = 300
        parameters.max_speech_duration_s = 12
        parameters.speech_pad_ms = 200
        let found = samples.withUnsafeBufferPointer {
            whisper_vad_segments_from_samples(detector, parameters, $0.baseAddress, Int32($0.count))
        }
        guard let found else { return nil }
        defer { whisper_vad_free_segments(found) }
        return (0..<whisper_vad_segments_n_segments(found)).map {
            // The detector reports hundredths of a second.
            Coverage.Span(start: Double(whisper_vad_segments_get_segment_t0(found, $0)) / 100,
                          end: Double(whisper_vad_segments_get_segment_t1(found, $0)) / 100)
        }
    }

    private func load(_ model: URL) throws {
        if loaded == model, context != nil { return }
        if let context { whisper_free(context) }
        var settings = whisper_context_default_params()
        settings.use_gpu = true
        settings.flash_attn = true
        context = whisper_init_from_file_with_params(model.path, settings)
        loaded = context == nil ? nil : model
        if context == nil { throw TranscriberError.load }
    }

    func unload() {
        queue.async {
            if let context = self.context { whisper_free(context) }
            self.context = nil
            self.loaded = nil
        }
    }

    func transcribe(_ samples: [Float], model: URL, abort: AbortFlag) async throws -> [TranscribedSegment] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.run(samples, model: model, abort: abort) })
            }
        }
    }

    private func run(_ samples: [Float], model: URL, abort: AbortFlag) throws -> [TranscribedSegment] {
        if abort.isSet { throw CancellationError() }
        try load(model)
        guard let context else { throw TranscriberError.load }

        var parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.print_special = false
        parameters.translate = false
        parameters.no_context = true
        parameters.suppress_blank = true
        parameters.suppress_nst = true
        parameters.greedy.best_of = 1
        parameters.n_threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        parameters.abort_callback = { pointer in
            guard let pointer else { return false }
            return Unmanaged<AbortFlag>.fromOpaque(pointer).takeUnretainedValue().isSet
        }
        parameters.abort_callback_user_data = Unmanaged.passUnretained(abort).toOpaque()

        let status: Int32 = "ja".withCString { language in
            parameters.language = language
            return samples.withUnsafeBufferPointer {
                whisper_full(context, parameters, $0.baseAddress, Int32($0.count))
            }
        }
        if abort.isSet { throw CancellationError() }
        guard status == 0 else { throw TranscriberError.inference }

        return (0..<whisper_full_n_segments(context)).compactMap { index in
            guard let pointer = whisper_full_get_segment_text(context, index),
                  let text = String(validatingCString: pointer) else { return nil }
            return TranscribedSegment(
                start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100,
                text: text,
                silenceProbability: whisper_full_get_segment_no_speech_prob(context, index))
        }
    }
}

/// Chunk boundaries and clean-up of raw model output.
enum SpeechSegmenter {
    static let window = 28.0
    static let rate = Double(MediaAudio.sampleRate)

    /// Cuts at the quietest moment in the last seven seconds so sentences survive chunking.
    static func cut(_ samples: [Float]) -> Int {
        let frame = Int(rate * 0.3)
        let from = max(frame, samples.count - Int(rate * 7))
        guard samples.count - from > frame else { return samples.count }
        var best = samples.count, quietest = Float.greatestFiniteMagnitude
        for start in stride(from: from, to: samples.count - frame, by: frame / 3) {
            let level = MediaAudio.level(samples[start..<start + frame])
            if level <= quietest {
                quietest = level
                best = start + frame / 2
            }
        }
        return best
    }

    static func isSilent(_ samples: [Float]) -> Bool {
        let frame = Int(rate * 0.5)
        var start = 0
        while start < samples.count {
            if MediaAudio.level(samples[start..<min(start + frame, samples.count)]) > 0.004 { return false }
            start += frame
        }
        return true
    }

    /// Converts chunk-relative segments to absolute cues, dropping silence hallucinations and loops.
    static func cues(_ segments: [TranscribedSegment], offset: Double, length: Double, samples: [Float]) -> [Cue] {
        var result: [Cue] = []
        var repeats = 0
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = min(max(0, segment.start), length)
            let end = min(max(start, segment.end), length)
            guard !text.isEmpty, end - start > 0.05 else { continue }
            let range = Int(start * rate)..<min(samples.count, Int(end * rate))
            let level = range.isEmpty ? 0 : MediaAudio.level(samples[range])
            if level < 0.003 || (segment.silenceProbability > 0.6 && level < 0.02) { continue }
            if result.last?.text == text {
                repeats += 1
                if repeats >= 2 { continue }
            } else {
                repeats = 0
            }
            result.append(Cue(start: offset + start, end: offset + end, text: text))
        }
        return result
    }
}
