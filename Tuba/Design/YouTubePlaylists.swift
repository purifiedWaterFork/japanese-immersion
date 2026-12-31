import SwiftUI

// Everything here is covered by the youtube.force-ssl scope requested at sign-in.
extension YouTubeAccount {
    struct PlaylistVideo: Identifiable, Sendable {
        /// The playlistItem id, which is what YouTube needs to remove an entry.
        let id: String
        let clip: Clip
    }

    private struct PlaylistItemPage: Decodable {
        struct Item: Decodable {
            struct Snippet: Decodable {
                struct Resource: Decodable { let videoId: String? }
                let title: String?
                let videoOwnerChannelTitle: String?
                let videoOwnerChannelId: String?
                let resourceId: Resource?
            }
            struct Details: Decodable { let videoPublishedAt: String? }
            let id: String
            let snippet: Snippet?
            let contentDetails: Details?
        }
        let items: [Item]
        let nextPageToken: String?
    }

    private struct Created: Decodable { let id: String }
    private struct Entries: Decodable {
        struct Item: Decodable { let id: String }
        let items: [Item]?
    }

    func playlistVideos(_ playlistID: String, after cursor: String? = nil) async throws -> (videos: [PlaylistVideo], next: String?) {
        var fields = ["part": "snippet,contentDetails", "playlistId": playlistID, "maxResults": "50",
                      "fields": "nextPageToken,items(id,snippet(title,videoOwnerChannelTitle,videoOwnerChannelId,resourceId(videoId)),contentDetails(videoPublishedAt))"]
        fields["pageToken"] = cursor
        let data = try await api("playlistItems", fields)
        let page = try JSONDecoder().decode(PlaylistItemPage.self, from: data)
        let videos = page.items.compactMap { item -> PlaylistVideo? in
            // Deleted and private videos have no owner. They can't be played.
            guard let snippet = item.snippet, let id = snippet.resourceId?.videoId, Clip.valid(id),
                  let owner = snippet.videoOwnerChannelTitle else { return nil }
            let published = item.contentDetails?.videoPublishedAt.flatMap(Clip.publication)
            return PlaylistVideo(id: item.id, clip: Clip(id: id, title: snippet.title ?? "YouTube video", channel: owner,
                                                         channelID: snippet.videoOwnerChannelId ?? "", published: published))
        }
        return (videos, page.nextPageToken == cursor ? nil : page.nextPageToken)
    }

    /// The playlistItem id holding this video, or an empty string.
    func playlistEntry(_ playlistID: String, video: String) async throws -> String {
        let data = try await api("playlistItems", ["part": "id", "playlistId": playlistID, "videoId": video,
                                                   "fields": "items(id)"])
        return try JSONDecoder().decode(Entries.self, from: data).items?.first?.id ?? ""
    }

    func addToPlaylist(_ playlistID: String, video: String) async throws -> String {
        guard canWrite else { throw AccountError.upgrade }
        let resource: [String: String] = ["kind": "youtube#video", "videoId": video]
        let snippet: [String: Any] = ["playlistId": playlistID, "resourceId": resource]
        let body = try JSONSerialization.data(withJSONObject: ["snippet": snippet])
        let data = try await api("playlistItems", ["part": "snippet"], method: "POST", body: body)
        return try JSONDecoder().decode(Created.self, from: data).id
    }

    func removeFromPlaylist(entry: String) async throws {
        guard canWrite else { throw AccountError.upgrade }
        _ = try await api("playlistItems", ["id": entry], method: "DELETE")
    }

    /// New playlists are private.
    func createPlaylist(_ title: String) async throws -> ChannelPage.Entry {
        guard canWrite else { throw AccountError.upgrade }
        let body = try JSONSerialization.data(withJSONObject: [
            "snippet": ["title": title], "status": ["privacyStatus": "private"]
        ])
        let data = try await api("playlists", ["part": "snippet,status"], method: "POST", body: body)
        let entry = try JSONDecoder().decode(ChannelPage.Entry.self, from: data)
        playlists.removeAll { $0.id == entry.id }
        playlists.insert(entry, at: 0)
        return entry
    }
}

struct PlaylistView: View {
    @Environment(YouTubeAccount.self) private var account
    @Environment(Playback.self) private var player
    let playlist: ChannelPage.Entry
    @State private var videos: [YouTubeAccount.PlaylistVideo] = []
    @State private var cursor: String?
    @State private var loading = false
    @State private var loaded = false
    @State private var problem: String?

    var body: some View {
        List {
            Group {
                if !videos.isEmpty {
                    Button("Play all", systemImage: "play.fill") {
                        guard let first = videos.first else { return }
                        player.library.data.queue = videos.dropFirst().map(\.clip)
                        player.play(first.clip)
                    }
                }
                ForEach(videos) { video in
                    VideoCard(clip: video.clip, compact: true)
                        .swipeActions {
                            Button("Remove from playlist", systemImage: "trash", role: .destructive) { remove(video) }
                        }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if cursor != nil {
                    Button("Load more") { Task { await load(more: true) } }.frame(maxWidth: .infinity)
                }
            }.tubaRowBackground()
        }
        .modifier(FeedScrollFeedback())
        .oledList()
        .listStyle(.plain)
        .navigationTitle(playlist.snippet.title)
        .overlay {
            if loaded && videos.isEmpty && !loading && cursor == nil {
                ContentUnavailableView("No videos", systemImage: "rectangle.stack")
            }
        }
        .task(id: account.sessionID) { if !loaded { await load() } }
        .refreshable { await load() }
        .accountProblem($problem)
    }

    private func load(more: Bool = false) async {
        guard !loading, account.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await account.playlistVideos(playlist.id, after: more ? cursor : nil)
            if more {
                let known = Set(videos.map(\.id))
                videos += page.videos.filter { !known.contains($0.id) }
            } else {
                videos = page.videos
            }
            cursor = page.next
            loaded = true
        } catch {
            if !Task.isCancelled && !(error is CancellationError) { problem = error.localizedDescription }
        }
    }

    private func remove(_ video: YouTubeAccount.PlaylistVideo) {
        Task {
            do {
                try await account.removeFromPlaylist(entry: video.id)
                videos.removeAll { $0.id == video.id }
            } catch { problem = error.localizedDescription }
        }
    }
}

/// "Save to…" sheet for the watch page and video menus.
struct SaveSheet: View {
    @Environment(Library.self) private var library
    @Environment(YouTubeAccount.self) private var account
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    @State private var remoteName = ""
    @State private var localName = ""
    @State private var creating = false
    /// Playlist id to playlistItem id. An empty string means not included.
    @State private var entries: [String: String] = [:]
    @State private var working = Set<String>()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        row("Watch Later", icon: "clock", included: library.savedIDs.contains(clip.id)) {
                            library.toggle(clip, in: \.saved)
                        }
                    }
                    if account.connected && Clip.valid(clip.id) { youtube }
                    device
                }.tubaRowBackground()
            }
            .oledList()
            .navigationTitle("Save video").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: account.sessionID) {
                if account.connected && account.playlists.isEmpty && !account.busy { await account.refresh() }
            }
            .accountProblem($problem)
        }.presentationDetents([.medium, .large])
    }

    @ViewBuilder private var youtube: some View {
        Section("YouTube playlists") {
            if !account.canWrite {
                Text("Open You → Settings → YouTube account → Enable YouTube actions to change playlists.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(account.playlists) { playlist in
                let entry = entries[playlist.id]
                HStack {
                    row(playlist.snippet.title, icon: "list.bullet", included: entry?.isEmpty == false) {
                        toggle(playlist.id)
                    }.disabled(entry == nil || working.contains(playlist.id) || !account.canWrite)
                    if entry == nil || working.contains(playlist.id) { ProgressView() }
                }
                .task {
                    guard entries[playlist.id] == nil else { return }
                    let found = try? await account.playlistEntry(playlist.id, video: clip.id)
                    if !Task.isCancelled && entries[playlist.id] == nil { entries[playlist.id] = found ?? "" }
                }
            }
            if account.next["playlists"] != nil {
                Button("Load more") { Task { await account.refresh(more: "playlists") } }.disabled(account.busy)
            }
            if account.canWrite {
                HStack {
                    TextField("New private playlist", text: $remoteName)
                    Button("Create") { createRemote() }
                        .disabled(creating || remoteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.buttonStyle(.borderless)
            }
        }
    }

    private var device: some View {
        let key = localName.trimmingCharacters(in: .whitespacesAndNewlines)
        return Section("On this device") {
            ForEach(library.data.lists.keys.sorted(), id: \.self) { list in
                let included = library.data.lists[list]?.contains { $0.id == clip.id } == true
                row(list, icon: "list.bullet", included: included) {
                    if included { library.data.lists[list]?.removeAll { $0.id == clip.id } }
                    else {
                        library.data.lists[list]?.append(clip)
                        record()
                    }
                }
            }
            HStack {
                TextField("New playlist", text: $localName)
                Button("Create") {
                    library.data.lists[key] = [clip]
                    record()
                    localName = ""
                }.disabled(key.isEmpty || library.data.lists[key] != nil)
            }.buttonStyle(.borderless)
        }
    }

    private func row(_ title: String, icon: String, included: Bool, action: @escaping () -> Void) -> some View {
        Button { TubaHaptic.buttons.play(); action() } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Image(systemName: included ? "checkmark.square.fill" : "square")
                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(included ? .isSelected : [])
    }

    private func record() {
        if !library.privateMode { library.flow.record(.save, clip: clip) }
    }

    private func toggle(_ playlistID: String) {
        guard let entry = entries[playlistID], working.insert(playlistID).inserted else { return }
        // Tick the box immediately and undo it if YouTube refuses.
        entries[playlistID] = entry.isEmpty ? "pending" : ""
        Task {
            defer { working.remove(playlistID) }
            do {
                if entry.isEmpty {
                    entries[playlistID] = try await account.addToPlaylist(playlistID, video: clip.id)
                    record()
                } else {
                    try await account.removeFromPlaylist(entry: entry)
                }
            } catch {
                entries[playlistID] = entry
                problem = error.localizedDescription
            }
        }
    }

    private func createRemote() {
        let title = remoteName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !creating else { return }
        creating = true
        Task {
            defer { creating = false }
            do {
                let playlist = try await account.createPlaylist(title)
                remoteName = ""
                entries[playlist.id] = ""
                entries[playlist.id] = try await account.addToPlaylist(playlist.id, video: clip.id)
                record()
            } catch { problem = error.localizedDescription }
        }
    }
}
