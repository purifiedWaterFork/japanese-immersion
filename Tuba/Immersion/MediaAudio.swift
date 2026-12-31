@preconcurrency import AVFoundation
import Accelerate

enum MediaAudioError: LocalizedError {
    case noStream, download(Int), decode, export

    var errorDescription: String? {
        switch self {
        case .noStream: "This video has no audio stream that can be read ahead of playback."
        case .download(let status): "Audio download failed (HTTP \(status))."
        case .decode: "The audio couldn’t be decoded."
        case .export: "The sentence audio couldn’t be exported."
        }
    }
}

/// Audio that can be decoded ahead of the playhead. YouTube audio is fetched into a
/// temporary file and deleted when the video is closed; local files are read in place.
actor MediaAudio {
    static let sampleRate = 16_000
    static let temporary = FileManager.default.temporaryDirectory.appending(path: "ImmersionAudio", directoryHint: .isDirectory)

    private var files: [String: URL] = [:]
    private var pending: [String: Task<URL, Error>] = [:]

    func file(for clip: Clip, local: URL?) async throws -> URL {
        if let local { return local }
        if let existing = files[clip.id], FileManager.default.fileExists(atPath: existing.path) { return existing }
        if let task = pending[clip.id] { return try await task.value }
        let task = Task { try await Self.download(clip) }
        pending[clip.id] = task
        defer { pending[clip.id] = nil }
        let url = try await task.value
        files[clip.id] = url
        return url
    }

    func discard(except keep: String?) {
        for (id, task) in pending where id != keep { task.cancel() }
        for (id, url) in files where id != keep {
            try? FileManager.default.removeItem(at: url)
            files[id] = nil
        }
    }

    static func removeLeftovers() { try? FileManager.default.removeItem(at: temporary) }

    private static func download(_ clip: Clip) async throws -> URL {
        let source = try await MediaSource.resolve(clip, audio: true, alternate: true)
        guard !source.adaptive else { throw MediaAudioError.noStream }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let destination = temporary.appending(path: UUID().uuidString + ".m4a")
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw MediaAudioError.decode }
        let handle = try FileHandle(forWritingTo: destination)
        var complete = false
        defer {
            try? handle.close()
            if !complete { try? FileManager.default.removeItem(at: destination) }
        }
        // Ranged requests: single whole-file requests are throttled by the media host.
        // Several ranges are fetched at once, which shortens the wait for first subtitles.
        let step = 1_048_576
        let first = try await range(source.url, 0, step)
        try handle.write(contentsOf: first.data)
        if let total = first.total, total > step {
            guard total <= 600_000_000 else { throw MediaAudioError.decode }
            let url = source.url
            try await withThrowingTaskGroup(of: (offset: Int, data: Data).self) { group in
                var next = step
                var running = 0
                while next < total || running > 0 {
                    while running < 6 && next < total {
                        let offset = next, length = min(step, total - next)
                        next += length
                        running += 1
                        group.addTask {
                            let part = try await Self.range(url, offset, length)
                            guard part.data.count == length else { throw MediaAudioError.download(206) }
                            return (offset: offset, data: part.data)
                        }
                    }
                    guard let finished = try await group.next() else { break }
                    running -= 1
                    try handle.seek(toOffset: UInt64(finished.offset))
                    try handle.write(contentsOf: finished.data)
                }
            }
        }
        complete = true
        return destination
    }

    private static func range(_ url: URL, _ offset: Int, _ length: Int) async throws -> (data: Data, total: Int?) {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard status == 206 || (status == 200 && offset == 0) else { throw MediaAudioError.download(status) }
        let total = http?.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int($0) }
        if status == 206 && total == nil { throw MediaAudioError.download(status) }
        return (data, status == 206 ? total : nil)
    }

    static func duration(of url: URL) async throws -> Double {
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw MediaAudioError.decode }
        return seconds
    }

    /// Mono 16 kHz float samples for the requested range.
    static func samples(from url: URL, start: Double, end: Double) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaAudioError.decode }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000),
                                       end: CMTime(seconds: end, preferredTimescale: 48_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        guard reader.startReading() else { throw MediaAudioError.decode }
        var samples: [Float] = []
        samples.reserveCapacity(Int((end - start) * Double(sampleRate)) + sampleRate)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw MediaAudioError.decode }
            samples += chunk
        }
        guard reader.status == .completed else { throw MediaAudioError.decode }
        return samples
    }

    static func level(_ samples: ArraySlice<Float>) -> Float {
        samples.isEmpty ? 0 : samples.withUnsafeBufferPointer { vDSP.rootMeanSquare($0) }
    }

    /// Writes the range as AAC for an Anki card.
    static func export(from url: URL, start: Double, end: Double) async throws -> URL {
        guard end > start,
              let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetAppleM4A) else {
            throw MediaAudioError.export
        }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let destination = temporary.appending(path: "sentence-" + UUID().uuidString + ".m4a")
        session.timeRange = CMTimeRange(start: CMTime(seconds: max(0, start), preferredTimescale: 48_000),
                                        end: CMTime(seconds: end, preferredTimescale: 48_000))
        try await session.export(to: destination, as: .m4a)
        return destination
    }
}
