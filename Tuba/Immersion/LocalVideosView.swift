import SwiftUI
import UniformTypeIdentifiers

struct LocalVideosView: View {
    @Environment(Playback.self) private var playback
    @State private var store = LocalVideos.shared
    @State private var importingVideo = false
    @State private var subtitleTarget: String?

    var body: some View {
        List {
            ForEach(store.videos) { video in
                HStack {
                    Button(video.title) { playback.play(video.clip) }
                        .foregroundStyle(.primary)
                    Spacer()
                    Button(video.subtitle == nil ? "Add subtitles" : "Replace subtitles", systemImage: "captions.bubble") {
                        subtitleTarget = video.id
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .swipeActions {
                    Button("Remove", role: .destructive) { store.remove(video.id) }
                }
            }
            if store.videos.isEmpty {
                Text("Import MP4 or MOV videos from Files. They stay where they are and are not copied.")
                    .foregroundStyle(.secondary)
            }
            if let error = store.error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Local videos")
        .toolbar { Button("Import", systemImage: "plus") { importingVideo = true } }
        .fileImporter(isPresented: $importingVideo, allowedContentTypes: [.movie, .video], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { for url in urls { store.add(url) } }
        }
        // A second importer must live on a different view or SwiftUI ignores one of them.
        .background {
            Color.clear.fileImporter(isPresented: Binding(get: { subtitleTarget != nil }, set: { if !$0 { subtitleTarget = nil } }),
                                     allowedContentTypes: [.data, .text]) { result in
                if case .success(let url) = result, let target = subtitleTarget { store.attachSubtitle(url, to: target) }
                subtitleTarget = nil
            }
        }
    }
}
