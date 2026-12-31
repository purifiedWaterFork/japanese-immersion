import SwiftUI

/// Wraps individual characters like Japanese text and keeps each one tappable.
struct CharacterFlow: Layout {
    var centered = true
    var lineSpacing = 0.0

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var result: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var row: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty && row.width + size.width > width {
                result.append(row)
                row = ([], 0, 0)
            }
            row.indices.append(index)
            row.width += size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { result.append(row) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = rows(subviews, width: proposal.width ?? .greatestFiniteMagnitude)
        return CGSize(width: lines.map(\.width).max() ?? 0, height: lines.map(\.height).reduce(0, +) + lineSpacing * Double(max(0, lines.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in rows(subviews, width: bounds.width) {
            var x = centered ? bounds.midX - line.width / 2 : bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width
            }
            y += line.height + lineSpacing
        }
    }
}

struct TappableSentence: View {
    let text: String
    var centered = true
    var lineSpacing = 0.0
    let tap: (Int) -> Void

    var body: some View {
        CharacterFlow(centered: centered, lineSpacing: lineSpacing) {
            ForEach(Array(text.enumerated()), id: \.offset) { offset, character in
                Text(character.isNewline ? " " : String(character))
                    .contentShape(Rectangle())
                    .onTapGesture { tap(offset) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(0) }
    }
}

struct SubtitleOverlay: View {
    @Environment(ImmersionController.self) private var immersion
    var bottomInset: CGFloat = 0
    @State private var dragged: CGFloat = 0

    var body: some View {
        GeometryReader { area in
            let style = immersion.style
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                if let status = immersion.status {
                    Text(status)
                        .font(.caption)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: .capsule)
                        .foregroundStyle(.white)
                }
                if let cue = immersion.current, immersion.preference != .off {
                    if immersion.visibility == .visible || immersion.revealed {
                        SubtitleBox(style: style, text: cue.text) { immersion.open(cue, offset: $0) }
                            .frame(maxWidth: area.size.width * style.width)
                            // Drag the box up or down to move it.
                            .gesture(DragGesture(minimumDistance: 12)
                                .onChanged { dragged = $0.translation.height }
                                .onEnded { value in
                                    let change = -value.translation.height / max(1, area.size.height)
                                    immersion.style.lift = min(0.8, max(0, immersion.style.lift + change))
                                    dragged = 0
                                })
                            .id(cue.id)
                    } else if immersion.visibility == .onDemand {
                        Button("Show subtitle") { immersion.revealed = true }
                            .buttonStyle(.glass)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .offset(y: dragged - min(area.size.height * style.lift, max(0, area.size.height - 80)))
            .padding(.bottom, 8 + bottomInset)
        }
    }
}

/// Sentence navigation and the searchable transcript below the player.
struct TranscriptPanel: View {
    @Environment(ImmersionController.self) private var immersion
    @State private var query = ""
    @State private var editing: Cue?
    @State private var draft = ""
    @State private var settings = false
    @State private var appearance = false
    @State private var follow = true

    private var shown: [Cue] {
        query.isEmpty ? immersion.cues : immersion.cues.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                control("Previous sentence", "backward.end") { immersion.step(-1) }
                control("Replay sentence", "arrow.counterclockwise") { immersion.replay(thenPause: false) }
                control("Replay and pause", "repeat.1") { immersion.replay(thenPause: true) }
                control("Next sentence", "forward.end") { immersion.step(1) }
                Spacer()
                Menu {
                    Picker("Subtitle source", selection: Bindable(immersion).preference) {
                        ForEach(SubtitlePreference.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Visibility", selection: Bindable(immersion).visibility) {
                        ForEach(SubtitleVisibility.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Follow playback", isOn: $follow)
                    Button("Regenerate subtitles", systemImage: "arrow.clockwise") { immersion.regenerate() }
                    Button("Appearance", systemImage: "textformat.size") { appearance = true }
                    Button("Immersion settings", systemImage: "gearshape") { settings = true }
                } label: {
                    Image(systemName: "captions.bubble").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Subtitle options")
            }
            TextField("Search transcript", text: $query).textFieldStyle(.roundedBorder)
            if !immersion.sourceLabel.isEmpty {
                Text(immersion.sourceLabel).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(shown) { cue in
                            row(cue).id(cue.id)
                        }
                        if shown.isEmpty {
                            Text(immersion.status ?? "No subtitles yet").foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: immersion.current?.id) { _, id in
                    if follow && query.isEmpty, let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: $settings) { NavigationStack { ImmersionSettingsView() } }
        .sheet(isPresented: $appearance) {
            NavigationStack {
                SubtitleStyleView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { appearance = false } } }
            }
        }
        .alert("Edit subtitle", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Text", text: $draft)
            Button("Save") {
                if let editing { immersion.edit(editing.id, text: draft) }
                editing = nil
            }
            Button("Cancel", role: .cancel) { editing = nil }
        }
    }

    private func row(_ cue: Cue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button(Self.time(cue.start)) { immersion.seek(to: cue) }
                .font(.caption.monospacedDigit()).frame(minWidth: 52, alignment: .leading)
            TappableSentence(text: cue.text, centered: false) { immersion.open(cue, offset: $0) }
                .foregroundStyle(cue.id == immersion.current?.id ? Color.accentColor : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("Play from here", systemImage: "play") { immersion.seek(to: cue) }
                Button("Edit text", systemImage: "pencil") { draft = cue.text; editing = cue }
            } label: {
                Image(systemName: "ellipsis").frame(width: 28, height: 28)
            }
            .accessibilityLabel("Subtitle actions")
        }
    }

    private func control(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 44, height: 44) }
            .accessibilityLabel(title)
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
                             : String(format: "%d:%02d", total / 60, total % 60)
    }
}
