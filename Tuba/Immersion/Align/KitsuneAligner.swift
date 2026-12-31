import Foundation

struct TimedToken: Sendable {
    var text: String
    var start: Double
    var end: Double
}

enum AlignmentError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): "The subtitle timing model couldn’t run. " + reason
        }
    }
}

/// Kitsune p0.05b CTC recognition, used only for its token timestamps.
/// It runs on the CPU so it does not compete with whisper.cpp for the GPU.
final class KitsuneAligner: @unchecked Sendable {
    /// Seconds per CTC output frame (8x subsampling of 10 ms hops).
    static let frame = 0.08

    private static func resource(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Kitsune")
    }

    static var isAvailable: Bool {
        ["model.int8.onnx", "tokenizer.json", "nemo80_fbanks.npy"].allSatisfy { resource($0) != nil }
    }

    private let queue = DispatchQueue(label: "immersion.kitsune", qos: .userInitiated)
    private var session: OpaquePointer?
    private var mel: NemoMel?
    private var vocabulary: [Int: String] = [:]

    deinit { kitsune_close(session) }

    /// Tokens of 16 kHz mono audio, in seconds from the first sample.
    func tokens(in samples: [Float]) async throws -> [TimedToken] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.run(samples) })
            }
        }
    }

    private func load() throws {
        if session != nil { return }
        guard let model = Self.resource("model.int8.onnx"),
              let tokenizer = Self.resource("tokenizer.json"),
              let banks = Self.resource("nemo80_fbanks.npy"),
              let mel = NemoMel(npy: try Data(contentsOf: banks)) else {
            throw AlignmentError.unavailable("Its files are missing from the app.")
        }
        let vocabulary = Self.vocabulary(try Data(contentsOf: tokenizer))
        guard !vocabulary.isEmpty else { throw AlignmentError.unavailable("Its vocabulary is unreadable.") }
        var message = [CChar](repeating: 0, count: 256)
        let opened = message.withUnsafeMutableBufferPointer {
            kitsune_open(model.path, 2, $0.baseAddress, Int32($0.count))
        }
        guard let opened else {
            throw AlignmentError.unavailable(Self.string(message))
        }
        self.mel = mel
        self.vocabulary = vocabulary
        session = opened
    }

    private func run(_ samples: [Float]) throws -> [TimedToken] {
        try load()
        guard let session, let mel else { return [] }
        var (values, frames, valid) = mel.features(samples)
        guard valid > 1 else { return [] }
        var ids = [Int64](repeating: 0, count: frames / 8 + 2)
        var message = [CChar](repeating: 0, count: 256)
        let count = values.withUnsafeMutableBufferPointer { input in
            ids.withUnsafeMutableBufferPointer { output in
                message.withUnsafeMutableBufferPointer { error in
                    kitsune_run(session, input.baseAddress, Int32(frames), Int32(valid),
                                output.baseAddress, Int32(output.count), error.baseAddress, Int32(error.count))
                }
            }
        }
        guard count >= 0 else { throw AlignmentError.unavailable(Self.string(message)) }
        return Self.refine(Self.decode(Array(ids.prefix(Int(count))), vocabulary: vocabulary), samples: samples)
    }

    private static func string(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Token strings by id. Special tokens are left out so decoding skips them.
    static func vocabulary(_ json: Data) -> [Int: String] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let model = root["model"] as? [String: Any],
              let entries = model["vocab"] as? [String: Any] else { return [:] }
        var result: [Int: String] = [:]
        for (text, id) in entries {
            if let id = id as? Int, !["<unk>", "<pad>", "<blank>"].contains(text) { result[id] = text }
        }
        return result
    }

    /// CTC decoding: a repeated id extends its token; blanks separate tokens.
    static func decode(_ ids: [Int64], vocabulary: [Int: String]) -> [TimedToken] {
        var result: [TimedToken] = []
        var previous: Int64 = -1
        var open = false
        for (index, id) in ids.enumerated() {
            if id == previous {
                if open { result[result.count - 1].end = Double(index + 1) * frame }
                continue
            }
            previous = id
            open = false
            guard let piece = vocabulary[Int(id)] else { continue }
            // Punctuation and word markers carry no usable timing.
            let text = piece.replacingOccurrences(of: "\u{2581}", with: "")
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            result.append(TimedToken(text: text, start: Double(index) * frame, end: Double(index + 1) * frame))
            open = true
        }
        return result
    }

    /// CTC fires early after a pause and marks only the onset of the last sound.
    /// The audio energy says where speech really starts and stops.
    static func refine(_ tokens: [TimedToken], samples: [Float], rate: Double = 16_000) -> [TimedToken] {
        let step = 0.02
        let width = max(1, Int(rate * step))
        let levels: [Float] = stride(from: 0, to: samples.count, by: width).map { start in
            let end = min(start + width, samples.count)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            return (sum / Float(end - start)).squareRoot()
        }
        guard !levels.isEmpty, !tokens.isEmpty else { return tokens }
        let loud = levels.sorted()[levels.count * 95 / 100]
        let threshold = max(Float(0.004), loud * 0.08)
        func voiced(_ index: Int) -> Bool { levels.indices.contains(index) && levels[index] > threshold }

        var result = tokens
        var floor = 0.0
        for i in result.indices {
            var start = max(result[i].start, floor)
            let from = Int(start / step)
            if !(from..<from + 6).contains(where: voiced),
               let onset = (from + 6..<from + 36).first(where: voiced) {
                start = Double(onset) * step
            }
            result[i].start = start
            result[i].end = max(result[i].end, start + frame)
            floor = start
        }
        for i in result.indices {
            let next = i + 1 < result.count ? result[i + 1].start : Double(levels.count) * step
            guard next - result[i].end > 0.2 else { continue }
            var last = Int(result[i].end / step) - 1
            let limit = Int(min(next, result[i].end + 0.6) / step)
            var index = last + 1
            while index < limit && index - last <= 8 {
                if voiced(index) { last = index }
                index += 1
            }
            result[i].end = max(result[i].end, min(next, Double(last + 1) * step))
        }
        return result
    }
}
