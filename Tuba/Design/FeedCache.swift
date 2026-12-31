import Foundation

/// The last Home feed on disk, so the next launch has cards before the network answers.
/// Every snapshot carries the account, mode and web profile it was fetched for, and is
/// only ever returned to that same owner.
enum FeedCache {
    private struct Snapshot: Codable, Sendable {
        let owner: String
        let clips: [Clip]
    }

    private static var file: URL { URL.cachesDirectory.appending(path: "home-feed.json") }

    static func read(owner: String) async -> [Clip] {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
                  snapshot.owner == owner else { return [] }
            return snapshot.clips
        }.value
    }

    static func write(_ clips: [Clip], owner: String) {
        let snapshot = Snapshot(owner: owner, clips: Array(clips.prefix(30)))
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}
