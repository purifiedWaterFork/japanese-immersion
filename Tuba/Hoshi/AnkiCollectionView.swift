//
//  AnkiCollectionView.swift
//
//  Adapted from Hoshi Reader's AnkiSyncView, without media upload.
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UniformTypeIdentifiers

struct AnkiCollectionView: View {
    @State private var ankiManager = AnkiManager.shared
    @State private var syncManager = AnkiSyncManager.shared
    @State private var password = ""
    @State private var isLoggingIn = false
    @State private var loginError: String?
    @State private var isImporting = false
    @State private var importError: String?
    @FocusState private var focusedField: Field?
    
    private enum Field {
        case endpoint
        case username
        case password
    }
    
    private var isLoggedIn: Bool {
        syncManager.account != nil && !syncManager.isExpired
    }
    
    var body: some View {
        List {
            if let account = syncManager.account, !syncManager.isExpired {
                accountSection(account)
            } else {
                loginSection
            }
            
            if syncManager.account == nil {
                backupSection
            }
            
            if let notesState = syncManager.notesState {
                notesSection(notesState)
            }
            
            duplicateSection
            
            if syncManager.account != nil {
                Section {
                    Button("Log Out", role: .destructive) { syncManager.logout() }
                }
            }
        }
        .navigationTitle("Collection")
        .onDisappear { ankiManager.save() }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: ["colpkg", "apkg"].map { UTType(filenameExtension: $0)! }
        ) { result in
            if case .success(let url) = result {
                do {
                    try syncManager.importBackup(from: url)
                    importError = nil
                } catch {
                    importError = error.localizedDescription
                }
            }
        }
    }
    
    private var duplicateSection: some View {
        Section("Duplicate check") {
            Picker("Look in", selection: $ankiManager.duplicateScope) {
                Text("Whole collection").tag(DuplicateScope.collection)
                Text("Card's deck").tag(DuplicateScope.deck)
                Text("Deck and its parent").tag(DuplicateScope.deckroot)
            }
            Toggle("Check every note type", isOn: $ankiManager.checkAllModels)
        }
    }
    
    private func accountSection(_ account: AnkiSyncAccount) -> some View {
        Section {
            LabeledContent {
                Text(verbatim: account.username)
            } label: {
                Text("Account")
            }
            LabeledContent {
                Text(verbatim: account.endpoint.host() ?? "")
            } label: {
                Text("Server")
            }
        } header: {
            Text("Sync Server")
        } footer: {
            if let errorMessage = syncManager.errorMessage {
                Text(verbatim: errorMessage)
                    .foregroundStyle(.red)
            }
        }
    }
    
    private var loginSection: some View {
        Section {
            if syncManager.isExpired {
                Label {
                    Text("Login expired. Log in again.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.red)
            }
            
            TextField(text: $ankiManager.syncEndpoint, prompt: Text("Server URL")) {
                Text("Server")
            }
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focusedField, equals: .endpoint)
            .submitLabel(.next)
            .onSubmit { focusedField = .username }
            
            TextField(text: $ankiManager.syncUsername, prompt: Text("Username")) {
                Text("Username")
            }
            .keyboardType(.emailAddress)
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focusedField, equals: .username)
            .submitLabel(.next)
            .onSubmit { focusedField = .password }
            
            SecureField(text: $password, prompt: Text("Password")) {
                Text("Password")
            }
            .textContentType(.password)
            .focused($focusedField, equals: .password)
            .submitLabel(.go)
            .onSubmit(login)
            
            Button(action: login) {
                HStack {
                    Text("Log In")
                    Spacer()
                    if isLoggingIn {
                        ProgressView()
                    }
                }
            }
            .disabled(!canLogin)
        } header: {
            Text("Sync Server")
        } footer: {
            if let loginError {
                Text(verbatim: loginError)
                    .foregroundStyle(.red)
            }
        }
    }
    
    private var backupSection: some View {
        Section {
            Button {
                isImporting = true
            } label: {
                Text("Import Backup")
            }
        } header: {
            Text("Backup")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let importError {
                    Text(verbatim: importError)
                        .foregroundStyle(.red)
                }
                Text("Importing a .colpkg backup from Anki will allow the popup to check for duplicates without a sync server. It's recommended to do this periodically to reduce drift.")
            }
        }
    }
    
    private func notesSection(_ notesState: AnkiSyncManager.NotesState) -> some View {
        Section {
            LabeledContent {
                Text(syncManager.noteCount, format: .number)
            } label: {
                Text("Total")
            }
            LabeledContent {
                Text(notesState.updated, format: .relative(presentation: .named))
            } label: {
                Text("Last Updated")
            }
            
            if isLoggedIn {
                Button {
                    Task { await syncManager.update(force: true) }
                } label: {
                    HStack {
                        Text("Update Now")
                        Spacer()
                        if syncManager.isUpdating {
                            ProgressView()
                        }
                    }
                }
                .disabled(syncManager.isUpdating)
            }
        } header: {
            Text("Notes")
        }
    }
    
    private var serverURL: URL? {
        URL(string: ankiManager.syncEndpoint.trimmingCharacters(in: .whitespaces)).flatMap { $0.host() == nil ? nil : $0 }
    }
    
    private var canLogin: Bool {
        !isLoggingIn && serverURL != nil && !ankiManager.syncUsername.isEmpty && !password.isEmpty
    }
    
    private func login() {
        guard canLogin, let serverURL else {
            return
        }
        focusedField = nil
        isLoggingIn = true
        loginError = nil
        
        Task {
            do {
                try await syncManager.login(endpoint: serverURL, username: ankiManager.syncUsername, password: password)
                password = ""
                ankiManager.save()
            } catch AnkiSyncError.authFailed {
                loginError = String(localized: "Invalid username or password.")
            } catch {
                loginError = error.localizedDescription
            }
            isLoggingIn = false
            await syncManager.update(force: true)
        }
    }
}
