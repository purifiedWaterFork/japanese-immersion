import SwiftUI

/// The last Subscriptions feed, kept in memory so the tab never reopens empty.
@MainActor
private enum SubscriptionCache {
    static var key = ""
    static var channels: [FeedChannel] = []
    static var clips: [Clip] = []
    static var fetched = 0
    static var date = Date.distantPast
}

/// The Subscriptions tab: YouTube subscriptions plus channels followed on this device.
struct Following: View {
    @Environment(Library.self) private var store
    @Environment(YouTubeAccount.self) private var account
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var channels: [FeedChannel] = []
    @State private var clips: [Clip] = []
    @State private var fetched = 0
    @State private var busy = false
    @State private var filter = "All"
    @State private var message: String?
    @State private var loadedKey = ""

    private var key: String {
        account.sessionID.uuidString + String(account.connected) + store.data.follows.map(\.channelID).joined(separator: ",")
    }

    var body: some View {
        let edge = widthClass == .compact
        let rows = filtered
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if channels.isEmpty && clips.isEmpty {
                    if busy {
                        FeedSkeleton(edgeToEdge: edge).padding(.horizontal, edge ? -16 : 0)
                    } else {
                        ContentUnavailableView("No subscriptions", systemImage: "play.square.stack",
                            description: Text("Sign in under You, or follow a channel from a video’s menu."))
                    }
                } else {
                    channelRow
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(["All", "Today", "Unwatched", "Live"], id: \.self) { choice in
                                Chip(title: choice, selected: filter == choice) { filter = choice }
                            }
                        }.padding(.horizontal, 12)
                    }.scrollIndicators(.hidden).padding(.horizontal, -16)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 18, alignment: .top)], spacing: 22) {
                        ForEach(rows) { VideoCard(clip: $0, edgeToEdge: edge) }
                    }.padding(.horizontal, edge ? -16 : 0)
                    if busy {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if fetched < channels.count || account.next["subscriptions"] != nil {
                        Button("Load more") { Task { await loadMore() } }.buttonStyle(.glass).frame(maxWidth: .infinity)
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            }.padding(.horizontal).padding(.bottom, 30)
        }
        .modifier(FeedScrollFeedback())
        .oledCanvas()
        .navigationTitle("Subscriptions")
        .task(id: key) { await appear() }
        .refreshable { await refresh() }
    }

    private var filtered: [Clip] {
        let now = Date()
        return clips.filter { item in
            !store.membersOnly.contains(item.id) && !store.excluded.contains(item.id) && (filter == "All" ||
                (filter == "Today" && item.uploadAge(at: now) <= 86400) ||
                (filter == "Unwatched" && !store.watched.contains(item.id)) ||
                (filter == "Live" && (item.live == true || item.length.uppercased() == "LIVE")))
        }
    }

    private var channelRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(channels, id: \.id) { channel in
                    let owner = Clip(id: "", title: channel.title, channel: channel.title, channelID: channel.id)
                    NavigationLink {
                        ChannelView(owner: owner)
                    } label: {
                        VStack(spacing: 5) {
                            ChannelAvatar(clip: owner, size: 56)
                            Text(channel.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(width: 72)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 8)
        }
        .frame(height: 80)
        .scrollIndicators(.hidden)
        .modifier(FeedScrollFeedback(horizontal: true))
        .padding(.horizontal, -16)
    }

    private func appear() async {
        let requested = key
        // The key contains the account session, so another account never sees this.
        if SubscriptionCache.key == requested {
            channels = SubscriptionCache.channels
            clips = SubscriptionCache.clips
            fetched = SubscriptionCache.fetched
            loadedKey = requested
            if Date().timeIntervalSince(SubscriptionCache.date) < 600 { return }
        } else if loadedKey != requested {
            channels = []
            clips = []
            fetched = 0
        }
        await refresh()
    }

    private func remember(_ requested: String) {
        SubscriptionCache.key = requested
        SubscriptionCache.channels = channels
        SubscriptionCache.clips = clips
        SubscriptionCache.fetched = fetched
        SubscriptionCache.date = Date()
    }

    private func merged(_ remote: [ChannelPage.Entry]) -> [FeedChannel] {
        var seen = Set<String>()
        let subscribed = remote.compactMap { entry -> FeedChannel? in
            guard let id = entry.snippet.resourceId?.channelId else { return nil }
            return FeedChannel(id: id, title: entry.snippet.title)
        }
        let local = store.data.follows.map { FeedChannel(id: $0.channelID, title: $0.channel) }
        return (subscribed + local).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    private func refresh() async {
        if ScreenshotFixtures.enabled {
            clips = ScreenshotFixtures.clips
            channels = clips.enumerated().map { FeedChannel(id: "shot-channel-\($0.offset)", title: $0.element.channel) }
            fetched = channels.count
            loadedKey = key
            return
        }
        guard !TubaApp.testing else { return }
        let requested = key
        busy = true
        defer { busy = false }
        message = nil
        // The launch task may already be loading the account. Wait for it.
        while account.connected && account.busy && account.subscriptions.isEmpty {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        if account.connected && account.subscriptions.isEmpty { await account.refresh() }
        let list = merged(account.connected ? account.subscriptions : [])
        channels = list
        let batch = Array(list.prefix(18))
        var found: [Clip] = []
        for start in stride(from: 0, to: batch.count, by: 6) {
            let part = await PersonalFeed.uploads(Array(batch.dropFirst(start).prefix(6)), shorts: false)
            guard !Task.isCancelled, requested == key else { return }
            found += part
            // Show the first uploads at once when there is nothing on screen yet.
            if clips.isEmpty || loadedKey != requested { clips = sorted(found) }
        }
        if account.connected { found = await account.dates(found) }
        guard !Task.isCancelled, requested == key else { return }
        fetched = batch.count
        if !found.isEmpty || batch.isEmpty { clips = sorted(found) }
        else { message = "Couldn’t load uploads. Pull down to retry." }
        loadedKey = requested
        remember(requested)
    }

    private func loadMore() async {
        guard !busy else { return }
        let requested = key
        busy = true
        defer { busy = false }
        if fetched >= channels.count && account.next["subscriptions"] != nil {
            await account.refresh(more: "subscriptions")
            channels = merged(account.subscriptions)
        }
        let batch = Array(channels.dropFirst(fetched).prefix(12))
        var found = await PersonalFeed.uploads(batch, shorts: false)
        if account.connected { found = await account.dates(found) }
        guard !Task.isCancelled, requested == key else { return }
        fetched += batch.count
        let known = Set(clips.map(\.id))
        // Append so rows already on screen don't move.
        clips += sorted(found.filter { !known.contains($0.id) })
        remember(requested)
    }

    private func sorted(_ input: [Clip]) -> [Clip] {
        let now = Date()
        var seen = Set<String>()
        return input.filter { seen.insert($0.id).inserted }.map { ($0, $0.uploadAge(at: now)) }
            .sorted { $0.1 < $1.1 }.map(\.0)
    }

    nonisolated static func age(_ detail: String) -> Int {
        let words = detail.lowercased().split(separator: " ")
        for (index, word) in words.enumerated() where index > 0 {
            for (prefix, seconds) in ["second": 1, "minute": 60, "hour": 3600, "day": 86400, "week": 604800, "month": 2592000, "year": 31536000] where word.hasPrefix(prefix) {
                return min(9999, max(0, Int(words[index - 1]) ?? 1)) * seconds
            }
        }
        return Int.max
    }
}
