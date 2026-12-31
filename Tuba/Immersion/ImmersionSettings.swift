import SwiftUI
import UniformTypeIdentifiers

struct ImmersionSettingsView: View {
    @Environment(ImmersionController.self) private var immersion
    @Environment(\.dismiss) private var dismiss
    @State private var address = ModelStore.defaultAddress
    @State private var importing = false

    var body: some View {
        @Bindable var immersion = immersion
        let models = immersion.models
        Form {
            Section("Dictionary and Anki") {
                NavigationLink("Dictionaries") { DictionarySettingsView() }
                NavigationLink("Word audio sources") { AudioSourceSettingsView() }
                NavigationLink("AnkiMobile") { AnkiSettingsView() }
            }
            Section("Subtitles") {
                Picker("Source", selection: $immersion.preference) {
                    ForEach(SubtitlePreference.allCases) { Text($0.label).tag($0) }
                }
                Picker("Visibility", selection: $immersion.visibility) {
                    ForEach(SubtitleVisibility.allCases) { Text($0.label).tag($0) }
                }
                NavigationLink("Appearance") { SubtitleStyleView() }
                Toggle("Pause after each sentence", isOn: $immersion.autoPause)
                Toggle("Pause until subtitles are ready", isOn: $immersion.waitForSubtitles)
                Toggle("Generate the whole video", isOn: $immersion.generateWholeVideo)
                Button("Delete all generated subtitles", role: .destructive) {
                    immersion.cache.removeAll()
                    immersion.reload()
                }
            }
            Section("Mining") {
                Toggle("Review audio and screenshot first", isOn: $immersion.reviewBeforeMining)
                Stepper(value: $immersion.padding, in: 0...2, step: 0.05) {
                    Text(String(format: "Audio padding: %.2f s", immersion.padding))
                }
            }
            Section {
                ForEach(models.models, id: \.self) { url in
                    Button {
                        models.selectedName = url.lastPathComponent
                    } label: {
                        HStack {
                            Text(url.lastPathComponent).foregroundStyle(.primary)
                            Spacer()
                            if models.selected == url { Image(systemName: "checkmark") }
                        }
                    }
                    .swipeActions { Button("Delete", role: .destructive) { models.delete(url) } }
                }
                if let progress = models.progress {
                    ProgressView(value: progress) { Text("Downloading \(Int(progress * 100))%") }
                    Button("Cancel download", role: .cancel) { models.cancel() }
                } else {
                    TextField("Model address", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Download model (about 1.5 GB)") { models.download(address) }
                    Button("Import model file") { importing = true }
                }
                if let speed = immersion.speed {
                    LabeledContent("Transcription speed", value: String(format: "%.1fx real time", speed))
                }
                if let error = models.error { Text(error).foregroundStyle(.red) }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Keep the app open while downloading. The model stays on this device.")
            }
        }
        .navigationTitle("Immersion")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { models.importFile(url) }
        }
        .onDisappear { if immersion.cues.isEmpty { immersion.reload() } }
    }
}
