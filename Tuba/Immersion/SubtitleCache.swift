import CryptoKit
import Foundation

struct CachedSubtitles: Codable, Sendable {
    var key: String
    var generatedAt: Date
    var cues: [Cue]
    var coverage: Coverage
}

/// Generated subtitles live for 14 days from generation, then are regenerated on demand.
struct SubtitleCache: Sendable {
    static let lifetime: TimeInterval = 14 * 24 * 60 * 60
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "GeneratedSubtitles", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    static func key(media: String, model: String) -> String { media + "|ja|" + model + "|v3" }

    private func url(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: name + ".json")
    }

    static func expired(_ entry: CachedSubtitles, now: Date = Date()) -> Bool {
        now.timeIntervalSince(entry.generatedAt) >= lifetime
    }

    func load(_ key: String, now: Date = Date()) -> CachedSubtitles? {
        guard let data = try? Data(contentsOf: url(key)),
              let entry = try? JSONDecoder().decode(CachedSubtitles.self, from: data),
              entry.key == key else { return nil }
        if Self.expired(entry, now: now) {
            remove(key)
            return nil
        }
        return entry
    }

    func save(_ entry: CachedSubtitles) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url(entry.key), options: .atomic)
    }

    func remove(_ key: String) { try? FileManager.default.removeItem(at: url(key)) }

    func removeAll() { try? FileManager.default.removeItem(at: directory) }

    func purgeExpired(now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let entry = try? JSONDecoder().decode(CachedSubtitles.self, from: data),
                  !Self.expired(entry, now: now) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
        }
    }
}
