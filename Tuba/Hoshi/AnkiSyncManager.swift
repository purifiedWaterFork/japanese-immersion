//
//  AnkiSyncManager.swift
//  Hoshi Reader
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Security
import SQLite3

@Observable
@MainActor
final class AnkiSyncManager {
    static let shared = AnkiSyncManager(directory: try! BookStorage.getAppDirectory(), account: loadAccount())
    
    static let pendingLifetime: TimeInterval = 7 * 24 * 60 * 60
    
    private static let updateInterval: TimeInterval = 5 * 60
    private static let accountKey = "ankiSyncAccount"
    
    private(set) var account: AnkiSyncAccount? {
        didSet {
            if account != oldValue {
                saveAccount()
            }
        }
    }
    private(set) var isExpired = false
    private(set) var isUpdating = false
    private(set) var errorMessage: String?
    var notesState: NotesState?
    
    let notesURL: URL
    let pendingURL: URL
    
    @ObservationIgnored var db: OpaquePointer?
    @ObservationIgnored var pending: [AnkiPendingNote] = []
    @ObservationIgnored private var client: AnkiSyncClient?
    @ObservationIgnored private var lastUpdateCheck = Date.distantPast
    
    init(directory: URL, account: AnkiSyncAccount?) {
        notesURL = directory.appendingPathComponent("anki_notes.sqlite")
        pendingURL = directory.appendingPathComponent("anki_sync_pending.json")
        
        try? FileManager.default.removeItem(at: Self.temporaryURL(for: notesURL))
        openNotes()
        loadPending()
        setAccount(account)
    }
    
    func login(endpoint: URL, username: String, password: String) async throws {
        let client = AnkiSyncClient(endpoint: endpoint)
        try await client.login(username: username, password: password)
        
        setAccount(AnkiSyncAccount(endpoint: endpoint, currentEndpoint: client.endpoint, username: username, hkey: client.hkey))
        errorMessage = nil
    }
    
    func logout() {
        setAccount(nil)
    }
    
    func update(force: Bool = false) async {
        guard let client, !isExpired, !isUpdating, force || Date().timeIntervalSince(lastUpdateCheck) >= Self.updateInterval else {
            return
        }
        isUpdating = true
        defer { isUpdating = false }
        lastUpdateCheck = Date()
        
        do {
            try await updateNotes(client: client)
            prunePending()
            errorMessage = nil
        } catch {
            handle(error)
        }
        account?.currentEndpoint = client.endpoint
    }
    
    private func setAccount(_ account: AnkiSyncAccount?) {
        self.account = account
        client = account.map { AnkiSyncClient(endpoint: $0.currentEndpoint, hkey: $0.hkey) }
        isExpired = false
        lastUpdateCheck = .distantPast
    }
    
    private func saveAccount() {
        if let account, let data = try? JSONEncoder().encode(account) {
            Keychain.save(data, for: Self.accountKey)
        } else {
            Keychain.delete(Self.accountKey)
        }
    }
    
    private static func loadAccount() -> AnkiSyncAccount? {
        Keychain.get(accountKey).flatMap { try? JSONDecoder().decode(AnkiSyncAccount.self, from: $0) }
    }
    
    private func handle(_ error: Error) {
        if error as? AnkiSyncError == .authFailed {
            isExpired = true
        }
        errorMessage = error.localizedDescription
    }
}

/// Holds the sync key. The password itself is never stored.
private enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
    }

    static func save(_ data: Data, for key: String) {
        delete(key)
        var item = query(key)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ key: String) -> Data? {
        var item = query(key)
        item[kSecReturnData as String] = true
        var result: AnyObject?
        SecItemCopyMatching(item as CFDictionary, &result)
        return result as? Data
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
