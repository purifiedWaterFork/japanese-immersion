import SwiftUI

struct WatchView: View {
    @Environment(Playback.self) private var p
    @Environment(Library.self) private var library
    @Environment(YouTubeAccount.self) private var account
    @Environment(\.openURL) private var openURL

    @State private var web = false
    @State private var details = false
    @State private var queue = false
    @State private var comments = false
    @State private var discussion = DiscussionBuffer()
    @State private var focusComment:String?
    @State private var saving = false
    @State private var liveChat = LiveChatFeed()
    @AppStorage("showLiveChatOverlay") private var showLiveChatOverlay = true
    @State private var liveChatCollapsed = false
    @State private var liveChatPanelPosition:LiveChatOverlayPoint?
    @State private var liveChatButtonPosition:LiveChatOverlayPoint?
    @Environment(ImmersionController.self) private var immersion
    @AppStorage("watchShowsSubtitles") private var showTranscript = false

    private var liveChatOverlayVisible:Binding<Bool> {
        Binding(
            get:{ showLiveChatOverlay && !liveChatCollapsed },
            set:{ visible in
                if visible {
                    liveChatCollapsed = false
                    showLiveChatOverlay = true
                } else {
                    showLiveChatOverlay = false
                }
            }
        )
    }

    var body: some View {
        @Bindable var library = library
        @Bindable var p = p
        let fullScreen = p.fullScreen
        NavigationStack {
            if let clip = p.current {
                GeometryReader { safeArea in
                    GeometryReader { proxy in
                        let size = proxy.size
                        let isLandscape = size.width > size.height
                        let canOverlayChat = p.isLive && Clip.valid(clip.id) && isLandscape
                        let sideBySide = !fullScreen && isLandscape && size.width >= 640
                        // iPad landscape: video and details on the left, a column on the right.
                        let twoColumn = sideBySide && size.width >= 900 && !p.isLive && clip != .sample
                        let layout = sideBySide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
                        let column:CGFloat = twoColumn ? min(440,max(340,size.width * 0.32)) : max(290,size.width * 0.38)
                        let width:CGFloat = sideBySide ? size.width - column : size.width
                        let limit:CGFloat = size.height * (twoColumn ? 0.68 : 0.55)
                        let fitted:CGFloat = sideBySide && !twoColumn ? size.height : min(width * 9 / 16,limit)
                        let playerHeight:CGFloat = fullScreen ? size.height : fitted
                        let controlInsets = fullScreen ? safeArea.safeAreaInsets : EdgeInsets()
                        layout {
                            VStack(spacing:0) {
                                ZStack(alignment:.topLeading) {
                                    WatchPlayer(clip:clip,expanded:$p.fullScreen,web:$web,
                                                controlInsets:controlInsets,
                                                showLiveChatOverlay:canOverlayChat ? liveChatOverlayVisible : nil)
                                    if canOverlayChat && showLiveChatOverlay && !p.picture.active && p.error == nil {
                                        LiveChatOverlay(
                                            clip:clip,
                                            source:p.related,
                                            feed:liveChat,
                                            containerSize:CGSize(width:width,height:playerHeight),
                                            controlInsets:controlInsets,
                                            collapsed:$liveChatCollapsed,
                                            panelPosition:$liveChatPanelPosition,
                                            buttonPosition:$liveChatButtonPosition
                                        )
                                        .transition(.opacity)
                                    }
                                    if !p.isLive && p.error == nil && !p.picture.active {
                                        SubtitleOverlay(bottomInset:fullScreen ? 56 : 36)
                                    }
                                }
                                .frame(width:width,height:playerHeight)
                                if twoColumn { content(clip,showsUpNext:false) }
                            }
                            .frame(width:width)
                            let paneWidth = fullScreen ? 0 : (sideBySide ? size.width-width : size.width)
                            pane(clip,fullScreen:fullScreen,twoColumn:twoColumn)
                                .frame(width:paneWidth,height:fullScreen ? 0 : nil)
                                .clipped().accessibilityHidden(fullScreen)
                        }
                    }
                    .ignoresSafeArea(.container,edges:fullScreen ? .all : [])
                }
                .task(id:commentKey(clip)) {
                    await discussion.prefetch(clip:clip,player:p,account:account)
                }
                .onDisappear { discussion.reset() }
                .phoneRotation(p)
                .overlay {
                    if let lookup = immersion.lookup {
                        DictionaryPopupView(sentence:lookup.cue.text,offset:lookup.offset,
                                            context:{ await immersion.miningContext(for:lookup.cue) },
                                            onDismiss:{ immersion.closeLookup() })
                            .id(lookup.id)
                    }
                }
                .sheet(item:Bindable(immersion).review,onDismiss:{ immersion.finishReview(nil) }) { request in
                    ClipEditor(request:request)
                }
                .oledCanvas()
                .background { if fullScreen { Color.black.ignoresSafeArea() } }
                .statusBarHidden(fullScreen)
                .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
                .toolbar(.hidden,for:.navigationBar)
                .sheet(isPresented:$web) { WebSheet(clip:clip,seconds:p.isLive ? 0 : Int(p.elapsed)) }
                .onChange(of:clip.id) { _,_ in
                    comments = false
                    focusComment = nil
                }
                .onChange(of:p.related.liveChatToken) { _,_ in
                    liveChat.updateSource(p.related,for:clip.id)
                }
                .sheet(isPresented:$details) { VideoDetails(clip:clip) }
                .sheet(isPresented:$saving) { SaveSheet(clip:clip) }
                .sheet(isPresented:$queue) {
                    NavigationStack {
                        ClipList(name:"Queue",clips:$library.data.queue)
                            .toolbar { ToolbarItem(placement:.topBarLeading) { Button("Done") { queue = false } } }
                    }
                }
            }
        }
    }

    @ViewBuilder private func pane(_ clip:Clip,fullScreen:Bool,twoColumn:Bool) -> some View {
        if comments && p.isLive && Clip.valid(clip.id) {
            LiveChatInlinePanel(clip:clip,source:p.related,feed:liveChat) { closeComments() }
                .id(clip.id)
                .transition(.opacity)
        } else if comments && !p.isLive && clip != .sample {
            CommentsInlinePanel(clip:clip,source:p.related,buffer:discussion,focusID:focusComment) { closeComments() }
                .id(commentKey(clip))
                .transition(.opacity)
        } else if !p.isLive && clip != .sample {
            VStack(spacing:8) {
                HStack(spacing:8) {
                    Chip(title:"Subtitles",selected:showTranscript) { showTranscript = true }
                        .accessibilityIdentifier("panel-subtitles")
                    Chip(title:twoColumn ? "Up next" : "Video",selected:!showTranscript) { showTranscript = false }
                        .accessibilityIdentifier("panel-video")
                    Spacer(minLength:0)
                }.padding(.horizontal,12).padding(.top,8)
                if showTranscript && !fullScreen {
                    TranscriptPanel()
                } else if twoColumn {
                    ScrollView {
                        UpNext(queue:$queue,compact:true).padding(.horizontal,16).padding(.vertical,8)
                    }.modifier(FeedScrollFeedback()).id(clip.id)
                } else {
                    content(clip)
                }
            }
        } else {
            content(clip)
        }
    }

    private func closeComments() {
        withAnimation(.easeOut(duration:0.15)) {
            comments = false
            focusComment = nil
        }
    }

    private func openComments(_ id:String?) {
        withAnimation(.easeOut(duration:0.15)) {
            focusComment = id
            comments = true
        }
    }

    private func content(_ clip:Clip,showsUpNext:Bool = true) -> some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:12) {
                if let time = p.undoTime {
                    Button("Sponsor skipped · Undo",systemImage:"arrow.uturn.backward") {
                        p.undoTime = nil
                        p.seek(time)
                    }.buttonStyle(.glass)
                }
                Button { TubaHaptic.buttons.play(); details = true } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(clip.title).font(.title3.bold()).lineLimit(2)
                        Text([clip.metadata,"...more"].filter { !$0.isEmpty }.joined(separator:"  "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("Show video details and chapters")
                .accessibilityIdentifier("watch-title")
                if !clip.channel.isEmpty { channel(clip) }
                if clip != .sample { actions(clip) }
                else { Button("Close player",systemImage:"xmark") { p.close() } }
                if p.isLive && Clip.valid(clip.id) {
                    LiveChatBanner { openComments(nil) }
                } else if clip != .sample {
                    CommentsCard(discussion:discussion.value(for:clip.id,account:account)) { openComments($0) }
                }
                if let date = p.sleepUntil {
                    Label("Pausing at \(date.formatted(date:.omitted,time:.shortened))",systemImage:"moon.zzz")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if library.downloads.waiting.contains(where:{ $0.id == clip.id }) {
                    ProgressView("Downloading…").font(.caption)
                }
                if showsUpNext { UpNext(queue:$queue) }
            }.padding(.horizontal,16).padding(.vertical,12)
        }.modifier(FeedScrollFeedback()).id(clip.id)
    }

    private func commentKey(_ clip:Clip) -> String { clip.id + account.sessionID.uuidString + (p.isLive ? "-live" : "") }

    private func channel(_ clip:Clip) -> some View {
        let channels = clip.channels
        return VStack(alignment:.leading,spacing:8) {
            ForEach(Array(channels.enumerated()),id:\.offset) { _,entry in
                let target = channels.count > 1 ? entry.ownerClip : clip
                HStack(spacing:10) {
                    if target.channelID.isEmpty {
                        ChannelIdentity(clip:target)
                            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    } else {
                        NavigationLink {
                            ChannelView(owner:target)
                        } label: {
                            ChannelIdentity(clip:target)
                                .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        ChannelButton(clip:target).id(target.channelID).layoutPriority(1)
                    }
                }
            }
        }
    }

    private func actions(_ clip:Clip) -> some View {
        let saved = library.savedIDs.contains(clip.id)
        return ScrollView(.horizontal) {
            HStack(spacing:8) {
                HStack(spacing:0) {
                    RatingButton(clip:clip) { liked in
                        PillLabel(title:liked ? "Liked" : "Like",icon:liked ? "hand.thumbsup.fill" : "hand.thumbsup",filled:false)
                    }
                    Divider().frame(height:22)
                    RatingButton(clip:clip,rating:.dislike) { disliked in
                        PillLabel(title:disliked ? "Disliked" : "Dislike",
                                  icon:disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",showsTitle:false,filled:false)
                    }
                }.background(Color.primary.opacity(0.1),in:Capsule())
                ShareLink(item:clip.link) { PillLabel(title:"Share",icon:"arrowshape.turn.up.right") }
                Button { TubaHaptic.buttons.play(); saving = true } label: {
                    PillLabel(title:saved ? "Saved" : "Save",icon:saved ? "bookmark.fill" : "bookmark")
                }
                download(clip)
                if p.isLive {
                    Button { TubaHaptic.buttons.play(); comments ? closeComments() : openComments(nil) } label: {
                        PillLabel(title:"Live chat",icon:"bubble.left.and.text.bubble.right")
                    }
                }
                Menu {
                    Button("Play next",systemImage:"text.line.first.and.arrowtriangle.forward") { p.enqueue(clip,first:true) }
                    Button("Add to queue",systemImage:"text.badge.plus") { p.enqueue(clip) }
                    Button("Save to playlist",systemImage:"music.note.list") { saving = true }
                    Divider()
                    Button("Web player",systemImage:"globe") { p.pause(); web = true }
                    Button("Open in YouTube",systemImage:"arrow.up.right") {
                        openURL(p.isLive ? clip.link : clip.link.appending(queryItems:[.init(name:"t",value:String(Int(p.elapsed)))]))
                    }
                    Divider()
                    Button("Close player",systemImage:"xmark",role:.destructive) { p.close() }
                } label: { PillLabel(title:"More",icon:"ellipsis",showsTitle:false) }
            }.buttonStyle(.plain).padding(.horizontal,16)
        }
        .scrollIndicators(.hidden)
        .modifier(FeedScrollFeedback(horizontal:true))
        .padding(.horizontal,-16)
    }

    @ViewBuilder private func download(_ clip:Clip) -> some View {
        if Clip.valid(clip.id) && !p.isLive {
            let downloads = library.downloads
            if downloads.waiting.contains(where:{ $0.id == clip.id }) {
                Button { downloads.cancel(clip.id) } label: { PillLabel(title:"Cancel",icon:"xmark.circle") }
            } else if downloads.clips.contains(where:{ $0.id == clip.id }) {
                PillLabel(title:"Downloaded",icon:"checkmark.circle")
            } else {
                Button { TubaHaptic.buttons.play(); downloads.start(clip) } label: {
                    PillLabel(title:"Download",icon:"arrow.down.to.line")
                }
            }
        }
    }
}

// Its own view so the playback clock only redraws this card.
private struct CommentsCard: View {
    @AppStorage("timestampRGB") private var timestampRGB = Palette.red
    @Environment(Playback.self) private var playback
    @State private var selectedID:String?
    let discussion:DiscussionStart?
    let open:(String?) -> Void

    var body:some View {
        let timed = discussion?.featured(at:playback.elapsed,duration:playback.duration,keeping:selectedID)
        let row = timed ?? discussion?.discussion.rows.first
        VStack(alignment:.leading,spacing:8) {
            Button { TubaHaptic.buttons.play(); open(nil) } label: {
                HStack {
                    Text("Comments").font(.subheadline.bold())
                    Spacer()
                    Image(systemName:"chevron.up.chevron.down").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Comments")
            if let row {
                Button { TubaHaptic.buttons.play(); open(row.id) } label: {
                    Text(row.author).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if !row.text.isEmpty {
                    let highlight = Palette.color(timestampRGB)
                    Text(row.linkedText(thread:true,highlight:highlight)).font(.footnote).lineLimit(2,reservesSpace:true)
                        .tint(highlight)
                        .environment(\.openURL,OpenURLAction { url in
                            if url.host == "thread" { open(row.id); return .handled }
                            if url.host == "time",let seconds = Double(url.lastPathComponent) {
                                playback.seek(seconds)
                                return .handled
                            }
                            return .discarded
                        })
                } else {
                    Text("GIF / Image").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("View comments").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(12).tubaCardBackground(in:.rect(cornerRadius:12))
        .onChange(of:row?.id,initial:true) { _,id in selectedID = id }
    }
}

enum WatchLayout {
    static func columns(_ size:DynamicTypeSize) -> Int {
        if size.isAccessibilitySize { return size >= .accessibility3 ? 1 : 2 }
        return size > .large ? 3 : 6
    }
}

private struct UpNext: View {
    @Environment(Playback.self) private var p
    @Environment(Library.self) private var library
    @Binding var queue: Bool
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    var body: some View {
        @Bindable var p = p
        let items = library.data.queue
        let layout = typeSize > .large ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) :
            AnyLayout(HStackLayout(spacing:8))
        let related = p.upNext
        let suggestions = related.isEmpty && ScreenshotFixtures.enabled ?
            ScreenshotFixtures.clips.filter { $0.id != p.current?.id } : related
        let rows = suggestions.filter { $0.id != items.first?.id }
        let edge = !compact && widthClass == .compact
        LazyVStack(alignment:.leading,spacing:12) {
            layout {
                Text("Up next").font(.headline)
                if typeSize <= .large { Spacer(minLength:0) }
                if !items.isEmpty {
                    Button { TubaHaptic.buttons.play(); queue = true } label: {
                        Label("Queue \(items.count)",systemImage:"list.bullet")
                            .font(.caption.bold()).frame(minHeight:44)
                    }.accessibilityLabel("Queue \(items.count)")
                }
                Toggle("Autoplay",isOn:$p.autoplay).font(.caption).controlSize(.small).fixedSize()
            }
            if let first = items.first {
                Button { TubaHaptic.buttons.play(); p.next() } label: {
                    Label(first.title,systemImage:"forward.end.fill").lineLimit(2)
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).multilineTextAlignment(.leading)
                }
            }
            if compact {
                ForEach(rows) { VideoCard(clip:$0,compact:true) }
            } else {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:310),spacing:16,alignment:.top)],spacing:20) {
                    ForEach(rows) { VideoCard(clip:$0,edgeToEdge:edge) }
                }.padding(.horizontal,edge ? -16 : 0)
            }
            if suggestions.isEmpty {
                if p.loadingUpNext { FeedSkeleton(edgeToEdge:edge).padding(.horizontal,edge ? -16 : 0) }
                else if let clip = p.current, Clip.valid(clip.id) {
                    Button("Retry suggestions",systemImage:"arrow.clockwise") { p.retryUpNext(clip) }
                        .font(.subheadline).buttonStyle(.glass)
                }
            }
        }
    }
}

private struct VideoDetails: View {
    @Environment(Playback.self) private var p
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        Text(clip.title).font(.headline).textSelection(.enabled)
                        if !clip.metadata.isEmpty { Text(clip.metadata).font(.caption).foregroundStyle(.secondary) }
                        if !p.related.description.isEmpty {
                            Text(p.related.description).font(.callout).textSelection(.enabled)
                        }
                    }
                    if !p.related.chapters.isEmpty {
                        Section("Chapters") {
                            ForEach(p.related.chapters) { chapter in
                                Button {
                                    TubaHaptic.buttons.play()
                                    p.seek(Double(chapter.id))
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text(WatchTime.label(Double(chapter.id))).monospacedDigit()
                                        Text(chapter.title).foregroundStyle(.primary)
                                    }
                                }
                            }
                        }
                    }
                    Section("Playback") { PlaybackDetails() }
                    if Clip.valid(clip.id) && !p.isLive { TranscriptInsightSection(clip:clip) }
                }.tubaRowBackground()
            }
            .oledList()
            .navigationTitle("Video details").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }.presentationDetents([.medium,.large])
    }
}
