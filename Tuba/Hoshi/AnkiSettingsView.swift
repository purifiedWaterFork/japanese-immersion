//
//  AnkiSettingsView.swift
//  Adapted from Hoshi Reader's AnkiView (AnkiMobile only).
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

struct AnkiSettingsView: View {
    @State private var ankiManager = AnkiManager.shared
    @State private var queue = AnkiQueue.shared
    @State private var collection = AnkiSyncManager.shared
    @State private var confirmFetch = false

    private let maxFormats = 3

    var body: some View {
        List {
            Section {
                Button("Fetch decks and models from AnkiMobile") {
                    confirmFetch = true
                }
            } footer: {
                if !ankiManager.isConnected {
                    Text("AnkiMobile is required to mine words.")
                }
            }

            Section {
                NavigationLink {
                    AnkiCollectionView()
                } label: {
                    LabeledContent("Collection") {
                        switch collection.notesState?.source {
                        case .sync: Text("Synced")
                        case .backup: Text("Backup")
                        case nil: Text("None")
                        }
                    }
                }
            } footer: {
                Text("Import an Anki backup or log in to a sync server so the popup can tell which words you already have.")
            }

            if !queue.pending.isEmpty {
                Section {
                    ForEach(queue.pending) { export in
                        Button {
                            queue.retry(export)
                        } label: {
                            LabeledContent {
                                Text("Retry")
                            } label: {
                                Text(verbatim: export.expression)
                                Text(export.created, format: .dateTime.month().day().hour().minute())
                            }
                        }
                    }
                    .onDelete { offsets in
                        for export in offsets.map({ queue.pending[$0] }) {
                            queue.delete(export)
                        }
                    }
                } header: {
                    Text("Unsent cards")
                } footer: {
                    Text("AnkiMobile did not confirm these. Check Anki before retrying, or swipe to delete.")
                }
            }

            if ankiManager.isConnected {
                Section {
                    ForEach(ankiManager.cardFormats) { cardFormat in
                        NavigationLink {
                            AnkiCardFormatView(formatId: cardFormat.id)
                        } label: {
                            Label {
                                Text(verbatim: cardFormat.name)
                            } icon: {
                                AnkiCardFormatIcon(icon: cardFormat.icon)
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { ankiManager.cardFormats[$0].id }
                        for id in ids {
                            ankiManager.deleteCardFormat(id: id)
                        }
                    }
                    .deleteDisabled(ankiManager.cardFormats.count <= 1)

                    Button("Add Format") {
                        ankiManager.addCardFormat()
                    }
                    .disabled(ankiManager.cardFormats.count >= maxFormats)
                } header: {
                    Text("Formats")
                }

                Section("Options") {
                    Toggle("Allow Adding Duplicates", isOn: $ankiManager.allowDupes)
                    Toggle("Disable Show Notes Button", isOn: $ankiManager.disableShowNotes)
                    Toggle("Compact Glossaries", isOn: $ankiManager.compactGlossaries)
                    Toggle("Embed Dictionary Images", isOn: $ankiManager.embedMedia)
                    Toggle("Show All Handlebars", isOn: $ankiManager.showAllHandlebars)
                }
            }
        }
        .navigationTitle("Anki")
        .onDisappear { ankiManager.save() }
        .alert("Fetch from AnkiMobile?", isPresented: $confirmFetch) {
            Button("OK") { ankiManager.requestInfo() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will clear your current mappings.")
        }
        .alert("Error", isPresented: .init(
            get: { ankiManager.errorMessage != nil },
            set: { if !$0 { ankiManager.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: ankiManager.errorMessage ?? "")
        }
    }
}

struct AnkiCardFormatIcon: View {
    let icon: String

    var body: some View {
        if icon.hasSuffix(".small") {
            Image(systemName: String(icon.dropLast(".small".count)))
                .imageScale(.small)
        } else {
            Image(systemName: icon)
        }
    }
}
