import CHoshiDicts
import SwiftUI

/// Hoshi's lookup popup over arbitrary text, with nested lookups. Fills its container.
struct DictionaryPopupView: View {
    private struct Popup: Identifiable {
        let id = UUID()
        /// Nil for the first popup, which is centred in the container.
        var selection: SelectionData?
        let sentence: String
        let clozeOffset: Int?
        let content: String
        let entries: [[String: Any]]
        let styles: [String: String]
        var clearSelection = false
    }

    private let sentence: String
    private let offset: Int
    private let context: @MainActor () async -> MiningContext
    private let onDismiss: @MainActor () -> Void

    @State private var popups: [Popup] = []
    @State private var message: String?
    @State private var anki = AnkiManager.shared

    init(
        sentence: String,
        offset: Int,
        context: @escaping @MainActor () async -> MiningContext,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        self.sentence = sentence
        self.offset = offset
        self.context = context
        self.onDismiss = onDismiss
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.25)
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }

                ForEach(popups) { popup in
                    popupView(popup, size: proxy.size)
                        .zIndex(Double(100 + index(of: popup.id)))
                }

                if let message {
                    Text(message)
                        .multilineTextAlignment(.center)
                        .padding(20)
                        .glassEffect(.regular, in: .rect(cornerRadius: 12))
                        .padding()
                }
            }
        }
        .task { await start() }
        .onDisappear { PopupWebViewPool.shared.deactivate() }
        .alert("Anki", isPresented: .init(
            get: { anki.errorMessage != nil },
            set: { if !$0 { anki.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: anki.errorMessage ?? "")
        }
    }

    private func popupView(_ popup: Popup, size: CGSize) -> some View {
        let config = UserConfig.shared
        let width = min(CGFloat(config.popupWidth), size.width - 12)
        let rootRect = CGRect(
            x: (size.width - width) / 2,
            y: max(0, (size.height - CGFloat(config.popupHeight)) / 2 - 4),
            width: 1, height: 0)
        let selection = popup.selection
            ?? SelectionData(text: "", sentence: popup.sentence, rect: rootRect, clozeOffset: popup.clozeOffset)
        let id = popup.id

        return PopupView(
            isVisible: .constant(true),
            selectionData: selection,
            content: popup.content,
            lookupEntries: popup.entries,
            dictionaryStyles: popup.styles,
            screenSize: size,
            isVertical: false,
            isFullWidth: false,
            clearSelection: popup.clearSelection,
            onTextSelected: { select($0, above: id) },
            onTapOutside: { truncate(to: index(of: id) + 1) },
            onSwipeDismiss: { close(id) },
            onMine: { content, selected, formatId in
                var mining = await context()
                if mining.sentence.isEmpty { mining.sentence = selected.sentence }
                return await AnkiManager.shared.addNote(
                    content: content, context: mining, clozeOffset: selected.clozeOffset, formatId: formatId)
            }
        )
    }

    private func start() async {
        guard popups.isEmpty else { return }
        let dictionaries = DictionaryManager.shared
        LocalFileServer.shared.setAudioServer(enabled: UserConfig.shared.enableLocalAudio)
        await LookupEngine.shared.waitUntilReady()
        PopupWebViewPool.shared.activate()

        guard offset >= 0, offset < sentence.count else {
            onDismiss()
            return
        }
        if dictionaries.termDictionaries.isEmpty {
            message = "Import a dictionary in Settings to look up words."
            return
        }
        let text = String(sentence.dropFirst(offset))
        let cloze = String(sentence.prefix(offset)).utf16.count
        if let popup = makePopup(text: text, sentence: sentence, clozeOffset: cloze, selection: nil) {
            popups = [popup.popup]
        } else {
            message = "No results."
        }
    }

    private func makePopup(
        text: String, sentence: String, clozeOffset: Int?, selection: SelectionData?
    ) -> (popup: Popup, matched: Int)? {
        let config = UserConfig.shared
        let results = LookupEngine.shared.lookup(text, maxResults: config.maxResults, scanLength: config.scanLength)
        guard let first = results.first else { return nil }
        var styles: [String: String] = [:]
        for style in LookupEngine.shared.getStyles() {
            styles[String(style.dict_name)] = String(style.styles)
        }
        let built = PopupView.buildContent(lookupResults: results, userConfig: config)
        let popup = Popup(
            selection: selection, sentence: sentence, clozeOffset: clozeOffset,
            content: built.content, entries: built.lookupEntries, styles: styles)
        return (popup, String(first.matched).count)
    }

    /// A word tapped inside a popup opens another one on top of it.
    private func select(_ selection: SelectionData, above id: UUID) -> Int? {
        truncate(to: index(of: id) + 1)
        guard let child = makePopup(
            text: selection.text, sentence: selection.sentence,
            clozeOffset: selection.clozeOffset, selection: selection)
        else { return nil }
        popups.append(child.popup)
        return child.matched
    }

    private func close(_ id: UUID) {
        let position = index(of: id)
        if position == 0 {
            onDismiss()
        } else {
            popups[position - 1].clearSelection.toggle()
            truncate(to: position)
        }
    }

    private func index(of id: UUID) -> Int {
        popups.firstIndex { $0.id == id } ?? 0
    }

    private func truncate(to count: Int) {
        if popups.count > count {
            popups.removeLast(popups.count - count)
        }
    }
}
