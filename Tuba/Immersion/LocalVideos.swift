import Foundation
import Observation

struct LocalVideo: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var bookmark: Data
    var subtitle: String?

    var clip: Clip { Clip(id: id, title: title, channel: "On this device") }
}

/// Videos imported from Files. Only a bookmark is stored, so large files are not copied.
@MainActor @Observable
final class LocalVideos {
    static let shared = LocalVideos()

    private(set) var videos: [LocalVideo] = []
    var error: String?
    @ObservationIgnored private var open: [String: URL] = [:]

    private var directory: URL { URL.applicationSupportDirectory.appending(path: "LocalVideos", directoryHint: .isDirectory) }
    private var index: URL { directory.appending(path: "index.json") }

    private init() {
        if let data = try? Data(contentsOf: index), let stored = try? JSONDecoder().decode([LocalVideo].self, from: data) {
            videos = stored
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(videos) { try? data.write(to: index, options: .atomic) }
    }

    func add(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData()
            videos.insert(LocalVideo(id: "local:" + UUID().uuidString,
                                     title: url.deletingPathExtension().lastPathComponent,
                                     bookmark: bookmark), at: 0)
            error = nil
            save()
        } catch {
            self.error = "Couldn’t add that video."
        }
    }

    func url(for id: String) -> URL? {
        if let url = open[id] { return url }
        guard let video = videos.first(where: { $0.id == id }) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: video.bookmark, bookmarkDataIsStale: &stale) else { return nil }
        // Access stays open while the app runs; playback and audio decoding both need it.
        _ = url.startAccessingSecurityScopedResource()
        open[id] = url
        return url
    }

    /// Stores a copy of an external subtitle file beside the index.
    func attachSubtitle(_ url: URL, to id: String) {
        guard let position = videos.firstIndex(where: { $0.id == id }) else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 20_000_000,
              !SubtitleFile.parse(data, fileExtension: url.pathExtension).isEmpty else {
            error = "No subtitles could be read from that file."
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString + "." + url.pathExtension.lowercased()
        do {
            try data.write(to: directory.appending(path: name), options: .atomic)
            videos[position].subtitle = name
            error = nil
            save()
        } catch {
            self.error = "Couldn’t save the subtitle file."
        }
    }

    func subtitles(for id: String) -> [Cue] {
        guard let name = videos.first(where: { $0.id == id })?.subtitle,
              let data = try? Data(contentsOf: directory.appending(path: name)) else { return [] }
        return SubtitleFile.parse(data, fileExtension: (name as NSString).pathExtension)
    }

    func remove(_ id: String) {
        open.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
        videos.removeAll { $0.id == id }
        save()
    }
}
