import SwiftUI

enum ChannelTab:String,CaseIterable {
    case featured = "Featured", uploads = "Uploads", shorts = "Shorts", streams = "Livestreams", recommended = "Recommended"

    var list:ChannelList? {
        switch self {
        case .uploads: .videos
        case .shorts: .shorts
        case .streams: .streams
        case .featured,.recommended: nil
        }
    }

    func feed(_ id:String, order:ChannelOrder = .latest, search:String = "") -> Feed {
        if !search.isEmpty { return .channelSearch(id,search) }
        if let list, order != .latest { return .channelSorted(id,list,order) }
        return switch self {
        case .featured: .channelHome(id)
        case .uploads,.recommended: .channel(id)
        case .shorts: .channelShorts(id)
        case .streams: .channelStreams(id)
        }
    }
}

struct ChannelView: View {
    @Environment(Library.self) private var library
    @AppStorage("flowNeuro") private var flowEnabled = false
    let owner:Clip
    @State private var tab = ChannelTab.featured
    @State private var profile:Page?
    @State private var order = ChannelOrder.latest
    @State private var query = ""
    @State private var search = ""

    private var creator:Clip {
        var clip = owner
        if let profile {
            if !profile.owner.isEmpty { clip.channel = profile.owner }
            clip.creator = profile.creator ?? owner.creator
        }
        return clip
    }

    var body:some View {
        Browsing(feed:tab.feed(owner.channelID,order:order,search:search),owner:creator,
                 channelHeader:ChannelHeader(owner:creator,banner:profile?.banner,tab:$tab,order:$order,searching:!search.isEmpty),onChannelPage:{ page in
            if profile == nil || page.banner != nil { profile = page }
        })
            .id([tab.rawValue,order.rawValue,search,tab == .recommended && flowEnabled && !library.privateMode ? "personal" : ""])
            .searchable(text:$query,prompt:"Search this channel")
            .onSubmit(of:.search) { search = query.trimmingCharacters(in:.whitespacesAndNewlines) }
            .onChange(of:query) { _,text in if text.isEmpty { search = "" } }
            .navigationTitle(creator.channel)
            .navigationBarTitleDisplayMode(.inline)
    }

}

struct ChannelHeader: View {
    let owner:Clip
    let banner:URL?
    @Binding var tab:ChannelTab
    @Binding var order:ChannelOrder
    let searching:Bool

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            if let banner {
                CachedArtwork(url:banner,size:.banner,mode:.fit) { Color.clear.aspectRatio(6,contentMode:.fit) }
                    .frame(minWidth:0,maxWidth:.infinity).clipShape(.rect(cornerRadius:14))
                    .accessibilityHidden(true)
            }
            HStack {
                ChannelIdentity(clip:owner)
                Spacer()
                ChannelAlertButton(clip:owner)
                ChannelButton(clip:owner)
            }
            if searching {
                Text("Search results").font(.headline)
            } else {
                tabs
                if tab.list != nil {
                    Picker("Sort",selection:$order) {
                        ForEach(ChannelOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of:order) { _,_ in TubaHaptic.buttons.play() }
                }
            }
        }
    }

    private var tabs: some View {
            ScrollView(.horizontal) {
                HStack(spacing:8) {
                    ForEach(ChannelTab.allCases,id:\.self) { choice in
                        Button(choice.rawValue) { TubaHaptic.buttons.play(); tab = choice }
                            .font(.subheadline.weight(.semibold)).buttonStyle(.bordered)
                            .buttonBorderShape(.capsule).tint(tab == choice ? Color.accentColor : .secondary)
                            .accessibilityAddTraits(tab == choice ? .isSelected : [])
                    }
                }
            }.scrollIndicators(.hidden).modifier(FeedScrollFeedback(horizontal:true))
    }
}
