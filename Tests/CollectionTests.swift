import SQLite3
import XCTest
import ZIPFoundation
@testable import Tuba

final class CollectionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A backup shaped like Anki's: a zip holding a zstd-compressed SQLite file.
    @MainActor private func backup() throws -> URL {
        let database = folder.appendingPathComponent("source.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE col (mod INTEGER, scm INTEGER, usn INTEGER);
            CREATE TABLE notetypes (id INTEGER, name TEXT);
            CREATE TABLE decks (id INTEGER, name TEXT);
            CREATE TABLE cards (id INTEGER, nid INTEGER, did INTEGER, odid INTEGER);
            CREATE TABLE notes (id INTEGER, mid INTEGER, flds TEXT);
            INSERT INTO col VALUES (1, 1, 1);
            INSERT INTO notetypes VALUES (10, 'Lapis');
            INSERT INTO decks VALUES (100, 'Mining'), (101, 'Other');
            INSERT INTO notes VALUES (1000, 10, '<b>食べる</b>' || char(31) || 'to eat');
            INSERT INTO cards VALUES (1, 1000, 100, 0);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let compressed = AnkiSyncClient.compress(try Data(contentsOf: database))
        let url = folder.appendingPathComponent("collection.colpkg")
        let archive = try Archive(url: url, accessMode: .create)
        try archive.addEntry(with: "collection.anki21b", type: .file, uncompressedSize: Int64(compressed.count)) { position, size in
            compressed.subdata(in: Int(position)..<Int(position) + size)
        }
        return url
    }

    @MainActor func testImportedBackupFindsDuplicates() throws {
        let manager = AnkiSyncManager(directory: folder, account: nil)
        try manager.importBackup(from: backup())

        XCTAssertEqual(manager.noteCount, 1)
        XCTAssertTrue(manager.isDuplicate(word: "食べる", noteType: "Lapis", deck: "Mining", scope: .collection, checkAllModels: false))
        XCTAssertTrue(manager.isDuplicate(word: "食べる", noteType: "Lapis", deck: "Mining", scope: .deck, checkAllModels: false))
        XCTAssertFalse(manager.isDuplicate(word: "食べる", noteType: "Lapis", deck: "Other", scope: .deck, checkAllModels: false))
        XCTAssertFalse(manager.isDuplicate(word: "飲む", noteType: "Lapis", deck: "Mining", scope: .collection, checkAllModels: false))
        XCTAssertEqual(manager.duplicates(word: "食べる", noteType: "Basic", deck: "Mining", scope: .collection, checkAllModels: true), [1000])
    }

    @MainActor func testNewlyMinedWordsCountBeforeTheNextImport() throws {
        let manager = AnkiSyncManager(directory: folder, account: nil)
        try manager.importBackup(from: backup())
        manager.noteAdded(word: "飲む", noteType: "Lapis", deck: "Mining")

        XCTAssertTrue(manager.isDuplicate(word: "飲む", noteType: "Lapis", deck: "Mining", scope: .collection, checkAllModels: false))
    }

    func testChannelSortButtons() {
        func chip(_ text: String, _ token: String) -> [String: Any] {
            ["chipViewModel": ["text": text, "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": token]]]]]
        }
        let header: [String: Any] = ["chipBarViewModel": ["chips": [chip("Latest", "a"), chip("Popular", "b"), chip("Oldest", "c")]]]

        XCTAssertEqual(FeedParser.sortTokens(header), ["Latest": "a", "Popular": "b", "Oldest": "c"])
    }
}
