import SwiftUI

extension Palette {
    /// The default dark canvas. An explicit theme or background colour still wins.
    static let youtubeDark = 0x0F0F0F
}

/// The colour behind the feed, for chrome that has to hide scrolling content.
struct CanvasColor: View {
    @AppStorage("theme") private var theme = "Dark"
    @AppStorage("backgroundRGB") private var backgroundRGB = Palette.unset
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let rgb = Palette.effectiveBackgroundRGB(theme: theme, backgroundRGB: backgroundRGB)
            ?? (scheme == .dark ? Palette.youtubeDark : nil) {
            Palette.color(rgb)
        } else {
            Color(.systemBackground)
        }
    }
}

struct Chip: View {
    let title: String
    var icon: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button { TubaHaptic.buttons.play(); action() } label: {
            Group {
                if let icon { Label(title, systemImage: icon) } else { Text(title) }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
            .background(selected ? Color.primary : Color.primary.opacity(0.1), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The capsule used by the watch page's action row.
struct PillLabel: View {
    let title: String
    let icon: String
    var showsTitle = true
    var filled = true

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            if showsTitle { Text(title).lineLimit(1) }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 14)
        .frame(minWidth: 44, minHeight: 38)
        .background(Color.primary.opacity(filled ? 0.1 : 0), in: Capsule())
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

struct ChannelAvatar: View {
    let clip: Clip
    var size: CGFloat = 36
    @Environment(YouTubeAccount.self) private var account
    @Environment(Library.self) private var library

    var body: some View {
        let photo = ChannelDirectory.shared.records[clip.channelID]?.photo ?? clip.creator?.photo
        CachedArtwork(url: photo, size: .avatar) {
            Circle().fill(.secondary.opacity(0.25)).overlay {
                Text(String(clip.channel.prefix(1)).uppercased()).font(.system(size: size * 0.42, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: clip.channelID + account.sessionID.uuidString) {
            guard !clip.channelID.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            await ChannelDirectory.shared.request(clip, account: account, allowPublic: !library.privateMode)
        }
    }
}

struct BrandLogo: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(.rect(cornerRadius: 7))
                .accessibilityHidden(true)
            Text("Immerse")
                .font(.title3.weight(.bold))
                .tracking(-0.6)
                .lineLimit(1)
        }
    }
}

/// Placeholder cards for a feed that has nothing cached yet.
struct FeedSkeleton: View {
    var edgeToEdge = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 18, alignment: .top)], spacing: 22) {
            ForEach(0..<4, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    Rectangle().fill(.quaternary).aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: edgeToEdge ? 0 : 12))
                    HStack(alignment: .top, spacing: 12) {
                        Circle().fill(.quaternary).frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 14)
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 170, height: 12)
                        }
                    }.padding(.horizontal, edgeToEdge ? 12 : 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading videos")
    }
}
