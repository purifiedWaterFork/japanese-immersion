import SwiftUI

struct LikedView: View {
    @Environment(YouTubeAccount.self) private var account
    @Environment(Library.self) private var store
    @Environment(Playback.self) private var p
    @State private var loadingMore = false

    var body: some View {
        @Bindable var store = store
        if !account.connected {
            ClipList(name:"Liked",clips:$store.data.liked)
        } else {
            let remote = account.likedVideos
            let remoteIDs = Set(remote.map(\.id))
            let localOnly = store.data.liked.filter { !remoteIDs.contains($0.id) }
            List {
                Group {
                    if !remote.isEmpty {
                        Button("Play all",systemImage:"play.fill") {
                            guard let first = remote.first else { return }
                            p.library.data.queue = Array((remote + localOnly).dropFirst())
                            p.play(first)
                        }
                    }
                    if !remote.isEmpty {
                        Section("YouTube") {
                            ForEach(Array(remote.enumerated()),id:\.element.id) { index,clip in
                                VideoCard(clip:clip,compact:true)
                                    .onAppear {
                                        if index >= remote.count - 3 {
                                            loadMore()
                                        }
                                    }
                            }
                        }
                    }
                    if !localOnly.isEmpty {
                        Section("On this device") {
                            ForEach(localOnly) { clip in
                                VideoCard(clip:clip,compact:true)
                                    .swipeActions {
                                        Button("Remove",role:.destructive) {
                                            store.data.liked.removeAll { $0.id == clip.id }
                                        }
                                    }
                            }
                        }
                    }
                    if loadingMore {
                        ProgressView().frame(maxWidth:.infinity)
                    } else if account.nextLikedPage != nil && !remote.isEmpty {
                        Button("Load more") { loadMore() }.frame(maxWidth:.infinity)
                    }
                }.tubaRowBackground()
            }
            .modifier(FeedScrollFeedback())
            .oledList()
            .listStyle(.plain)
            .navigationTitle("Liked")
            .overlay {
                if remote.isEmpty && localOnly.isEmpty {
                    if account.busy { ProgressView("Loading liked videos…") }
                    else { ContentUnavailableView("No liked videos",systemImage:"hand.thumbsup") }
                }
            }
            .task(id:account.sessionID) {
                if account.likedVideos.isEmpty && !account.busy {
                    await account.loadLiked()
                }
            }
            .refreshable { await account.loadLiked() }
        }
    }

    private func loadMore() {
        guard !loadingMore,let cursor = account.nextLikedPage else { return }
        loadingMore = true
        Task {
            defer { loadingMore = false }
            await account.loadLiked(after:cursor)
        }
    }
}

struct ClipList: View {
    let name: String
    @Binding var clips: [Clip]
    @Environment(Playback.self) var p
    var body: some View {
        List {
            Group {
                if !clips.isEmpty {
                    Button("Play all",systemImage:"play.fill") {
                        guard let first = clips.first else { return }
                        p.library.data.queue = Array(clips.dropFirst())
                        p.play(first)
                    }
                }
                ForEach(clips) { clip in VideoCard(clip:clip,compact:true) }
                    .onDelete { clips.remove(atOffsets:$0) }
                    .onMove { clips.move(fromOffsets:$0,toOffset:$1) }
            }.tubaRowBackground()
        }.modifier(FeedScrollFeedback()).oledList().listStyle(.plain).navigationTitle(name)
            .toolbar { EditButton() }
            .overlay { if clips.isEmpty { ContentUnavailableView("No videos",systemImage:"rectangle.stack") } }
    }
}

/// The You tab.
struct LibraryView: View {
    @Environment(YouTubeAccount.self) private var account
    @Environment(Library.self) var store
    @Binding var settings: Bool
    @State private var newList = false
    @State private var name = ""
    @State private var problem:String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:22) {
                if let warning = store.warning { Text(warning).foregroundStyle(.orange) }
                header
                if !store.data.history.isEmpty { history }
                playlists
                VStack(spacing:0) {
                    row("Downloads","arrow.down.circle") { DownloadsView() }
                    row("Local videos","film") { LocalVideosView() }
                    row("Immersion","character.book.closed") { ImmersionSettingsView() }
                    row("History","clock.arrow.circlepath") { LibraryHistory() }
                    if account.connected {
                        row("YouTube history","clock.badge.checkmark") { AccountHistory() }
                    }
                    row("YouTube account","person.badge.key") { AccountView() }
                }
            }.padding(.horizontal).padding(.vertical,12)
        }
        .modifier(FeedScrollFeedback())
        .oledCanvas()
        .navigationTitle("You")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                Button("Settings",systemImage:"gearshape") { settings = true }
            }.sharedBackgroundVisibility(.hidden)
        }
        .alert("New playlist",isPresented:$newList) {
            TextField("Name",text:$name)
            Button("Cancel",role:.cancel) {}
            if account.connected && account.canWrite {
                Button("Create on YouTube") { createRemote() }
            }
            Button("Create on this device") {
                let key = name.trimmingCharacters(in:.whitespacesAndNewlines)
                if !key.isEmpty && store.data.lists[key] == nil { store.data.lists[key] = [] }
            }
        }
        .accountProblem($problem)
    }

    private var header:some View {
        let title = account.channel?.snippet.title ?? (account.connected ? "Connected" : "Sign in")
        let owner = Clip(id:"",title:title,channel:title,channelID:account.channel?.id ?? "")
        return NavigationLink {
            if account.channel != nil { ChannelView(owner:owner) } else { AccountView() }
        } label: {
            HStack(spacing:14) {
                ChannelAvatar(clip:owner,size:72)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.title2.bold()).lineLimit(2)
                    Text(account.channel != nil ? "View channel" : "Your YouTube account")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var history:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("History").font(.title3.bold())
                Spacer()
                NavigationLink("View all") { LibraryHistory() }.font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:12) {
                    ForEach(Array(store.data.history.prefix(12))) { VideoCard(clip:$0).frame(width:210) }
                }
            }.scrollIndicators(.hidden).modifier(FeedScrollFeedback(horizontal:true))
        }
    }

    private var playlists:some View {
        @Bindable var store = store
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Playlists").font(.title3.bold())
                Spacer()
                Button("New playlist",systemImage:"plus") { name = ""; newList = true }
                    .labelStyle(.iconOnly).font(.title3).frame(minWidth:44,minHeight:44)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:12) {
                    tile("Watch Later","clock",store.data.saved.first) { ClipList(name:"Watch Later",clips:$store.data.saved) }
                    tile("Liked","hand.thumbsup",account.likedVideos.first ?? store.data.liked.first) { LikedView() }
                    tile("Queue","text.line.first.and.arrowtriangle.forward",store.data.queue.first) {
                        ClipList(name:"Queue",clips:$store.data.queue)
                    }
                    if account.connected {
                        ForEach(account.playlists) { playlist in
                            tile(playlist.snippet.title,"list.and.film",nil) { PlaylistView(playlist:playlist) }
                        }
                        if account.next["playlists"] != nil {
                            Button("Load more") { Task { await account.refresh(more:"playlists") } }
                                .buttonStyle(.glass).disabled(account.busy)
                        }
                    }
                    ForEach(store.data.lists.keys.sorted(),id:\.self) { key in
                        tile(key,"iphone",store.data.lists[key]?.first) {
                            ClipList(name:key,clips:Binding(get:{store.data.lists[key] ?? []}, set:{store.data.lists[key] = $0}))
                        }.contextMenu { Button("Delete",systemImage:"trash",role:.destructive) { store.data.lists[key] = nil } }
                    }
                }
            }.scrollIndicators(.hidden).modifier(FeedScrollFeedback(horizontal:true))
        }
    }

    private func tile<Destination:View>(_ title:String,_ icon:String,_ cover:Clip?,
                                        @ViewBuilder destination:@escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: {
            VStack(alignment:.leading,spacing:6) {
                Group {
                    if let cover, Clip.valid(cover.id) { Poster(clip:cover,size:.card) }
                    else { Rectangle().fill(.quaternary) }
                }
                .frame(width:150,height:84)
                .overlay(alignment:.bottomTrailing) {
                    Image(systemName:icon).font(.caption.bold()).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.75),in:.rect(cornerRadius:4)).padding(6)
                }
                .clipShape(.rect(cornerRadius:10))
                Text(title).font(.footnote.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            }.frame(width:150,alignment:.leading)
        }.buttonStyle(.plain)
    }

    private func row<Destination:View>(_ title:String,_ icon:String,
                                       @ViewBuilder destination:@escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing:16) {
                Image(systemName:icon).font(.title3).frame(width:28)
                Text(title)
                Spacer()
            }.frame(minHeight:52).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func createRemote() {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            do { _ = try await account.createPlaylist(title) }
            catch { problem = error.localizedDescription }
        }
    }
}

private struct LibraryHistory: View {
    enum Format:String,CaseIterable { case all = "All", videos = "Videos", shorts = "Shorts" }

    @Environment(Library.self) private var library
    @Environment(YouTubeAccount.self) private var account
    @State private var format = Format.all
    @State private var query = ""

    var body:some View {
        let local = library.data.history.filter(matches)
        let localIDs = Set(library.data.history.map(\.id))
        let imported = account.imported.filter { !localIDs.contains($0.id) && matches($0.clip) }
        List {
            Group {
                Picker("Format",selection:$format) {
                    ForEach(Format.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if !local.isEmpty {
                    Section("Watched in Tuba") {
                        ForEach(local) { clip in
                            historyRow(clip)
                                .swipeActions { Button("Remove",role:.destructive) { remove(clip.id) } }
                        }
                    }
                }
                if !imported.isEmpty {
                    Section("Google Takeout") {
                        ForEach(imported) { row in
                            VStack(alignment:.leading,spacing:6) {
                                historyRow(row.clip)
                                Text(row.time.formatted(date:.abbreviated,time:.shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if local.isEmpty && imported.isEmpty {
                    ContentUnavailableView("No matching history",systemImage:"clock.arrow.circlepath")
                }
            }.tubaRowBackground()
        }
        .modifier(FeedScrollFeedback())
        .oledList()
        .navigationTitle("History")
        .searchable(text:$query,prompt:"Search watch history")
    }

    private func matches(_ clip:Clip) -> Bool {
        (format == .all || clip.short == (format == .shorts)) &&
            (query.isEmpty || clip.title.localizedCaseInsensitiveContains(query) || clip.channel.localizedCaseInsensitiveContains(query))
    }
    private func historyRow(_ clip:Clip) -> some View {
        VStack(alignment:.leading,spacing:5) {
            if clip.short { Label("Short",systemImage:"rectangle.portrait").font(.caption).foregroundStyle(.secondary) }
            VideoCard(clip:clip,compact:true)
        }
    }
    private func remove(_ id:String) {
        var data = library.data
        data.history.removeAll { $0.id == id }
        data.position[id] = nil
        data.progress[id] = nil
        data.watchedIDs?.remove(id)
        library.data = data
    }
}

struct Preferences: View {
    @Environment(Playback.self) var player
    @Environment(Library.self) var store
    @Environment(\.dismiss) var dismiss
    @AppStorage("showContinue") private var showContinue = true
    @AppStorage("hideShorts") var hideShorts = false
    @AppStorage("exploreIncludeShorts") private var exploreIncludeShorts = true
    @AppStorage("directShorts") private var directShorts = false
    @AppStorage("preloadShorts") private var preloadShorts = true
    @AppStorage("theme") var theme = "Dark"
    @AppStorage("flowNeuro") private var flowNeuro = false
    @State private var confirm = false
    @State private var exportURL: URL?
    @State private var exportError = false
    var body: some View {
        @Bindable var player = player
        @Bindable var store = store
        NavigationStack {
            Form {
                Group {
                    Section {
                        NavigationLink {
                            AccountHistory()
                        } label: { Label("Import watch-history.json",systemImage:"square.and.arrow.down") }
                            .accessibilityIdentifier("settings-watch-history")
                        AccountLink()
                        CloudSettingsLink()
                        NavigationLink {
                            SpotifyView()
                        } label: { Label("Spotify taste",systemImage:"music.note.list") }
                            .accessibilityIdentifier("settings-spotify-taste")
                        if flowNeuro {
                            NavigationLink { FlowTasteView() } label: {
                                let persona = store.flow.state.home.persona
                                Label {
                                    VStack(alignment:.leading,spacing:2) {
                                        Text("Your taste")
                                        Text(persona.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName:persona.symbol) }
                            }.accessibilityIdentifier("flow-taste")
                        }
                        NavigationLink {
                            RecommendationSettings()
                        } label: { Label("Recommendations",systemImage:"sparkles") }
                        NavigationLink {
                            TranscriptInsightsSettings()
                        } label: { Label("Transcript Insights",systemImage:"text.bubble") }
                    }
                    Section("Appearance") {
                        Picker("Theme",selection:$theme) { ForEach(["System","Dark","OLED Black","Light"],id:\.self) { Text($0) } }
                        NavigationLink("Colors") { ColorSettings() }
                        NavigationLink("Haptics") { HapticSettings() }
                        Toggle("Show Continue Watching",isOn:$showContinue)
                        Toggle("Include Shorts in Explore",isOn:$exploreIncludeShorts)
                        Toggle("Hide Shorts tab",isOn:$hideShorts)
                        if !hideShorts {
                            Toggle("Open Shorts full screen",isOn:$directShorts)
                            Toggle("Preload nearby Shorts",isOn:$preloadShorts)
                        }
                    }
                    Section {
                        Picker("Preferred language",selection:$player.preferredLanguage) {
                            ForEach(PreferredLanguage.options) { option in
                                Text(PreferredLanguage.pickerLabel(for:option)).tag(option.code)
                            }
                        }
                        .accessibilityIdentifier("settings-preferred-language")
                        Toggle("Autoplay related videos",isOn:$player.autoplay)
                        Toggle("Skip creator sponsorships",isOn:$player.skipSponsors)
                        LabeledContent("Promoted cards",value:"Filtered")
                        LabeledContent("Playback",value:"Native")
                    } header: { Text("Playback") } footer: {
                        Text("Preferred language applies to video audio tracks, previews, captions and Transcript Insights when available. Tuba plays program streams and skips separate ad entries. Ads embedded in the stream may still play. YouTube can restrict unofficial playback. Optional SponsorBlock sends a four-character hash prefix to sponsor.ajay.app. Pausing history disables lookups.")
                    }
                    Section {
                        Toggle("Pause history and searches",isOn:$store.privateMode)
                        if let exportURL {
                            ShareLink(item:exportURL) { Label("Share library export",systemImage:"square.and.arrow.up") }
                        } else {
                            Button("Prepare library export",systemImage:"square.and.arrow.up") {
                                do {
                                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("Tuba-Library.json")
                                    try JSONEncoder().encode(store.data).write(to:file,options:[.atomic,.completeFileProtection])
                                    exportURL = file
                                } catch { exportError = true }
                            }
                        }
                        if exportError { Text("Couldn’t prepare export. Check available storage.").foregroundStyle(.orange) }
                        Button("Restore hidden videos") {
                            let ids = store.data.hidden
                            store.data.hidden.removeAll()
                            if !store.privateMode {
                                store.flow.edit { profile in
                                    for id in ids { profile.home.suppressedVideos?[id] = nil }
                                }
                            }
                        }.disabled(store.data.hidden.isEmpty)
                        Button("Clear local watch and search history",role:.destructive) { confirm = true }
                    } footer: { Text("New means unwatched in Tuba. Clearing history resets these badges. Private mode hides badges and stops saving playback history. YouTube actions still update your account.") }
                    Section("Diagnostics") {
                        Button("Play Apple test stream",systemImage:"waveform") {
                            dismiss()
                            Task { try? await Task.sleep(for:.milliseconds(450)); player.play(.sample) }
                        }
                        NavigationLink("Open source licenses") { LicensesView() }
                        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
                        LabeledContent("Tuba",value:"\(version) (build \(build))")
                        LabeledContent("Developer",value:"Peter D. Mora IV")
                        Link("GitHub repository",destination:URL(string:"https://github.com/pdmIV/Tuba")!)
                    }
                }.tubaRowBackground()
            }.oledList().navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
                .onDisappear { if let exportURL { try? FileManager.default.removeItem(at:exportURL) } }
                .confirmationDialog("Clear local history and playback positions?",isPresented:$confirm) {
                    Button("Clear history",role:.destructive) {
                        store.clearHistory()
                        if let exportURL { try? FileManager.default.removeItem(at:exportURL) }
                        exportURL = nil
                    }
                }
        }
    }
}

private struct HapticSettings:View {
    @AppStorage(TubaHaptic.buttons.rawValue) private var buttons = false
    @AppStorage(TubaHaptic.scrolling.rawValue) private var scrolling = false
    @AppStorage(TubaHaptic.swipes.rawValue) private var swipes = false
    @AppStorage(TubaHaptic.chapters.rawValue) private var chapters = false
    @AppStorage(TubaHaptic.strengthKey) private var strength = TubaHaptic.defaultStrength

    var body:some View {
        Form {
            Section {
                Toggle("Buttons and tabs",isOn:$buttons)
                Toggle("Feed scrolling",isOn:$scrolling)
                Toggle("Swipes",isOn:$swipes)
                Toggle("Chapter snapping",isOn:$chapters)
            } footer: {
                Text("Swipe feedback covers Shorts, horizontal rows and swiping down to minimize. Chapter snapping works with feedback off.")
            }
            Section("Strength") {
                HStack {
                    Text("Light")
                    Slider(value:$strength,in:0.2...1,step:0.1,onEditingChanged:{ editing in
                        if !editing { TubaHaptic.preview(strength) }
                    }).accessibilityLabel("Haptic strength")
                    Text("Strong")
                }
                Button("Try feedback") { TubaHaptic.preview(strength) }
            }
        }.navigationTitle("Haptics")
    }
}

private struct RecommendationSettings:View {
    @Environment(YouTubeAccount.self) private var account
    @AppStorage("signedInHomeMode") private var mode = HomeMode.hybrid
    @State private var connectHome = false
    @State private var disconnectHome = false
    @Environment(Library.self) private var library
    @AppStorage("flowNeuro") private var enabled = false
    @AppStorage("flowDiscovery") private var discovery = false
    @State private var confirm = false
    var body:some View {
        Form {
            Group {
                Section {
                    Picker("Signed-in Home", selection:$mode) {
                    ForEach(HomeMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("home-mode")
                switch mode {
                case .hybrid: Text("Rank YouTube Home videos with Tuba’s local recommendations.")
                case .youtube: Text("Use YouTube’s recommendations in order for Home and Shorts in For You. Tuba still filters watched, hidden and disliked videos.")
                case .flow: Text("Build Home from subscriptions, liked channels and local recommendations.")
                }
                if account.homeSession.identifier != nil {
                    Label("YouTube Home linked",systemImage:"link")
                    Button("Disconnect YouTube Home",role:.destructive) { disconnectHome = true }
                } else if mode.usesYouTube {
                    if account.connected {
                        Button("Connect YouTube Home") { connectHome = true }
                    } else {
                        Text("Sign in under YouTube account to connect your Home feed.").foregroundStyle(.secondary)
                    }
                }
            } header: { Text("For You") } footer: {
                Text("Hybrid and YouTube use a separate YouTube web sign-in stored on this device. If the feed is unavailable, Tuba falls back to FlowNeuro. Pausing history suspends the web feed.")
            }
            Section {
                Toggle("FlowNeuro",isOn:$enabled)
            } footer: {
                Text("Use Tuba’s on-device adaptation of FlowNeuro on Home and Shorts. It learns from playback, ratings, searches and hidden videos. Pausing history suspends learning and ranking.")
            }
            if enabled {
                Section {
                    Toggle("Discover related videos",isOn:$discovery)
                } footer: {
                    Text("On refresh and when loading more, send selected search terms, video IDs and channel IDs to YouTube for recommendations. Your profile stays on this device.")
                }
                profile("Home",library.flow.state.home)
                profile("Shorts",library.flow.state.shorts)
            }
            Section {
                Button("Reset recommendation profile",role:.destructive) { confirm = true }
                Link("Flow Android Client",destination:URL(string:"https://github.com/Flow-Tube/Flow")!)
            Link("How FlowNeuro works",destination:URL(string:"https://flow-tube.org/how-it-works")!)
            }
            }.tubaRowBackground()
        }
        .oledList()
        .navigationTitle("Recommendations")
        .sheet(isPresented:$connectHome) { HomeConnectionSheet() }
        .confirmationDialog("Clear the YouTube Home web session?",isPresented:$disconnectHome) {
            Button("Disconnect YouTube Home",role:.destructive) { account.homeSession.disconnect() }
        } message: { Text("You’ll stay signed in to your Tuba YouTube account.") }
        .confirmationDialog("Reset video, Shorts and music profiles?",isPresented:$confirm) {
            Button("Reset",role:.destructive) { library.flow.reset() }
        }
    }

    private func profile(_ label:String,_ profile:FlowProfile) -> some View {
        Section(label) {
            LabeledContent("Interactions",value:profile.interactions.formatted())
            if profile.interests.isEmpty { Text("Learning your interests").foregroundStyle(.secondary) }
            else { Text(profile.interests.prefix(6).joined(separator:" · ")).font(.subheadline) }
        }
    }
}
