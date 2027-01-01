import Foundation
import Observation

/// One card handed to AnkiMobile that has not reported success yet.
struct PendingExport: Codable, Identifiable {
    let id: UUID
    let expression: String
    /// Value of the note type's first field, used for duplicate marking.
    let word: String
    let deck: String
    let noteType: String
    let url: URL
    let created: Date
}

/// Persists unconfirmed exports and their media, and remembers which words were mined.
///
/// AnkiMobile only calls back on success, so a cancelled, failed or interrupted export
/// stays here until the user retries or deletes it.
@MainActor
@Observable
final class AnkiQueue {
    static let shared = AnkiQueue()

    private(set) var pending: [PendingExport] = []
    private var mined: Set<String> = []

    private static let screenshotName = "screenshot.jpg"
    private static let audioName = "sentence.m4a"

    private init() {
        guard let directory = try? Self.directory() else { return }
        pending = BookStorage.load([PendingExport].self, from: directory.appendingPathComponent("pending.json")) ?? []
        mined = BookStorage.load(Set<String>.self, from: directory.appendingPathComponent("mined.json")) ?? []
    }

    private static func directory() throws -> URL {
        try BookStorage.getAppDirectory().appendingPathComponent("AnkiQueue", isDirectory: true)
    }

    /// Copies the card's media somewhere durable and returns the URLs AnkiMobile downloads.
    static func storeMedia(id: UUID, context: MiningContext, format: AnkiCardFormat) -> (screenshot: String, sentenceAudio: String) {
        var screenshot = ""
        var audio = ""
        let used = Array(format.fieldMappings.values) + [format.tags]
        guard let folder = try? directory().appendingPathComponent(id.uuidString, isDirectory: true),
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return (screenshot, audio)
        }
        let base = "http://localhost:\(LocalFileServer.port)/media/\(id.uuidString)/"
        if used.contains(where: { $0.contains(Handlebars.screenshot.rawValue) }),
           let data = context.screenshot,
           (try? data.write(to: folder.appendingPathComponent(screenshotName), options: .atomic)) != nil {
            screenshot = base + screenshotName
        }
        if used.contains(where: { $0.contains(Handlebars.sentenceAudio.rawValue) }),
           let source = context.sentenceAudio,
           (try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(audioName))) != nil {
            audio = base + audioName
        }
        return (screenshot, audio)
    }

    /// Maps `/media/<uuid>/<name>` to a file. Anything else is refused.
    static func mediaFile(forPath path: String) -> URL? {
        let parts = path.split(separator: "/")
        guard parts.count == 3, parts[0] == "media",
              let id = UUID(uuidString: String(parts[1])),
              parts[2] == screenshotName || parts[2] == audioName,
              let folder = try? directory() else {
            return nil
        }
        return folder.appendingPathComponent(id.uuidString).appendingPathComponent(String(parts[2]))
    }

    func add(_ export: PendingExport) {
        pending.append(export)
        save()
    }

    func retry(_ export: PendingExport) {
        AnkiManager.shared.send(export.url)
    }

    func delete(_ export: PendingExport) {
        pending.removeAll { $0.id == export.id }
        if let folder = try? Self.directory().appendingPathComponent(export.id.uuidString) {
            try? FileManager.default.removeItem(at: folder)
        }
        save()
    }

    func succeeded(id: UUID) {
        guard let export = pending.first(where: { $0.id == id }) else { return }
        mined.insert(Self.key(export.word, export.noteType, export.deck))
        AnkiSyncManager.shared.noteAdded(word: export.word, noteType: export.noteType, deck: export.deck)
        delete(export)
        LocalFileServer.shared.clearMedia()
        NotificationCenter.default.post(name: AnkiManager.wordAddedNotification, object: nil)
    }

    func wasMined(word: String, noteType: String, deck: String) -> Bool {
        mined.contains(Self.key(word, noteType, deck))
    }

    private static func key(_ word: String, _ noteType: String, _ deck: String) -> String {
        [word, noteType, deck].joined(separator: "\u{1}")
    }

    private func save() {
        guard let directory = try? Self.directory() else { return }
        try? BookStorage.save(pending, inside: directory, as: "pending.json")
        try? BookStorage.save(mined, inside: directory, as: "mined.json")
    }
}
