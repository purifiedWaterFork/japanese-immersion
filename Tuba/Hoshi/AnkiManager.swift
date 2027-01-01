//
//  AnkiManager.swift
//  Hoshi Reader
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import UIKit

@Observable
@MainActor
class AnkiManager {
    static let shared = AnkiManager()
    
    var cardFormats: [AnkiCardFormat] = []
    
    var availableDecks: [String] = []
    var availableNoteTypes: [AnkiNoteType] = []
    
    var allowDupes: Bool = false
    var disableShowNotes: Bool = false
    var compactGlossaries: Bool = false
    var embedMedia: Bool = false
    
    var selectedGlossaryFallback: String = ""
    var popupSelectionTextFallback: String = ""
    var showAllHandlebars: Bool = false
    
    var errorMessage: String?
    var duplicateScope: DuplicateScope = .collection
    var checkAllModels = false
    var syncEndpoint = ""
    var syncUsername = ""
    
    var isConnected: Bool {
        !availableDecks.isEmpty
    }
    
    var needsAudio: Bool {
        cardFormats.contains { $0.fieldMappings.values.contains(Handlebars.audio.rawValue) }
    }
    
    var validFormatFlags: [Bool] {
        cardFormats.map { format in
            guard let noteTypeName = format.selectedNoteType,
                  let noteType = availableNoteTypes.first(where: { $0.name == noteTypeName }),
                  let firstField = noteType.fields.first else {
                return false
            }
            return format.fieldMappings[firstField] != nil
        }
    }
    
    static let wordAddedNotification = Notification.Name("hoshiWordAdded")
    
    private static let scheme = "immersion://"
    private static let fetchCallback = scheme + "ankiFetch"
    private static let successCallback = scheme + "ankiSuccess"
    
    private static let pasteboardType = "net.ankimobile.json"
    private static let infoCallback = "anki://x-callback-url/infoForAdding"
    private static let addNoteCallback = "anki://x-callback-url/addnote"
    private static let searchCallback = "anki://x-callback-url/search"
    
    private static let ankiConfig = "anki_config.json"
    
    private static let handlebarRegex = /\{.*?\}/
    
    private init() {
        load()
    }
    
    func requestInfo() {
        var urlComponents = URLComponents(string: Self.infoCallback)
        urlComponents?.queryItems = [
            URLQueryItem(name: "x-success", value: Self.fetchCallback)
        ]
        
        if let url = urlComponents?.url {
            open(url)
        }
    }
    
    func fetch(retryCount: Int = 0) {
        let delay = 0.8
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            self.performFetch(retryCount: retryCount)
        }
    }
    
    private func performFetch(retryCount: Int) {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.pasteboardType) else {
            if retryCount < 3 {
                fetch(retryCount: retryCount + 1)
                return
            }
            errorMessage = String(localized: "No data received from Anki. Please try again.")
            return
        }
        UIPasteboard.general.setData(Data(), forPasteboardType: Self.pasteboardType)
        
        guard let response = try? JSONDecoder().decode(AnkiResponse.self, from: data) else {
            let rawString = String(data: data, encoding: .utf8) ?? "Unable to read data"
            errorMessage = String(localized: "Failed to decode Anki response:\n\n\(rawString)")
            return
        }
        availableDecks = response.decks.map(\.name)
        availableNoteTypes = response.notetypes.map { AnkiNoteType(name: $0.name, fields: $0.fields.map(\.name)) }
        
        resetCardFormats()
        save()
    }
    
    func addNote(content: [String: String], context: MiningContext, clozeOffset: Int?, formatId: UUID) async -> Bool {
        guard let format = cardFormats.first(where: { $0.id == formatId }),
              let deck = format.selectedDeck,
              let noteType = format.selectedNoteType else {
            errorMessage = "Set up a deck and note type in Anki settings first."
            return false
        }
        
        let singleGlossaries: [String: String]
        if let singleGlossariesJson = content["singleGlossaries"],
           let singleGlossariesData = singleGlossariesJson.data(using: .utf8),
           let singleGlossariesParsed = try? JSONDecoder().decode([String: String].self, from: singleGlossariesData) {
            singleGlossaries = singleGlossariesParsed
        } else {
            singleGlossaries = [:]
        }
        
        let id = UUID()
        let media = AnkiQueue.storeMedia(id: id, context: context, format: format)
        let note = NoteValues(context: context, clozeOffset: clozeOffset, media: media, content: content, singleGlossaries: singleGlossaries)
        
        var values: [String: String] = [:]
        for (field, fieldContent) in format.fieldMappings {
            let value = fieldContent.replacing(Self.handlebarRegex) { match in
                handlebarToValue(handlebar: String(match.0), note: note)
            }
            if !value.isEmpty {
                values[field] = value
            }
        }
        
        if embedMedia, let json = content["dictionaryMedia"] {
            let dictMedia = (try? JSONDecoder().decode([DictionaryMedia].self, from: Data(json.utf8))) ?? []
            for item in dictMedia where values.values.contains(where: { $0.contains(item.filename) }) {
                let mediaData = LookupEngine.shared.getMediaFile(dictName: item.dictionary, mediaPath: item.path)
                let replacement = "data:\(mimeType(for: item.path));base64,\(mediaData.base64EncodedString())"
                values = values.mapValues { $0.replacingOccurrences(of: item.filename, with: replacement) }
            }
        }
        
        var queryItems = [
            URLQueryItem(name: "deck", value: deck),
            URLQueryItem(name: "type", value: noteType)
        ]
        for (field, value) in values {
            queryItems.append(URLQueryItem(name: "fld" + field, value: value))
        }
        
        let tags = resolveTags(format: format, note: note)
        if !tags.isEmpty {
            queryItems.append(URLQueryItem(name: "tags", value: tags))
        }
        
        if allowDupes {
            queryItems.append(URLQueryItem(name: "dupes", value: "1"))
        }
        
        let word = firstFieldWord(format: format) {
            handlebarToValue(handlebar: $0, note: note)
        } ?? ""
        var successComponents = URLComponents(string: Self.successCallback)
        successComponents?.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        queryItems.append(URLQueryItem(name: "x-success", value: successComponents?.string))
        
        var urlComponents = URLComponents(string: Self.addNoteCallback)
        urlComponents?.queryItems = queryItems
        
        guard let url = urlComponents?.url else {
            errorMessage = "Could not build the AnkiMobile request."
            return false
        }
        
        // Queued before leaving the app: only AnkiMobile's success callback removes it.
        AnkiQueue.shared.add(PendingExport(id: id, expression: content["expression"] ?? word, word: word, deck: deck, noteType: noteType, url: url, created: .now))
        send(url)
        return false
    }
    
    func send(_ url: URL) {
        LocalFileServer.shared.serveMedia()
        open(url)
    }
    
    private func open(_ url: URL) {
        HoshiIntegration.isLeavingForAnki = true
        UIApplication.shared.open(url) { opened in
            MainActor.assumeIsolated {
                if !opened {
                    HoshiIntegration.isLeavingForAnki = false
                    self.errorMessage = "Could not open AnkiMobile. Is it installed?"
                }
            }
        }
    }
    
    func checkDuplicates(fields: [String: String]) async -> [Bool] {
        let collection = AnkiSyncManager.shared
        if collection.account != nil {
            Task { await collection.update() }
        }
        return cardFormats.map { format in
            guard let word = firstFieldWord(format: format, resolve: { fields[$0] }),
                  let deck = format.selectedDeck,
                  let noteType = format.selectedNoteType else {
                return false
            }
            // A real collection also knows about deleted cards, so it replaces the local history.
            guard collection.notesState != nil else {
                return AnkiQueue.shared.wasMined(word: word, noteType: noteType, deck: deck)
            }
            return collection.isDuplicate(word: word, noteType: noteType, deck: deck,
                                          scope: duplicateScope, checkAllModels: checkAllModels)
        }
    }
    
    func showNotes(fields: [String: String], formatIndex: Int) async {
        guard cardFormats.indices.contains(formatIndex) else {
            return
        }
        let format = cardFormats[formatIndex]
        guard let noteTypeName = format.selectedNoteType,
              let noteType = availableNoteTypes.first(where: { $0.name == noteTypeName }),
              let firstField = noteType.fields.first,
              let word = firstFieldWord(format: format, resolve: { fields[$0] }),
              !word.isEmpty else {
            return
        }
        
        var query = "\(firstField):\"\(word.replacingOccurrences(of: "\"", with: ""))\""
        if let deck = format.selectedDeck {
            let ids = AnkiSyncManager.shared.duplicates(word: word, noteType: noteTypeName, deck: deck,
                                                        scope: duplicateScope, checkAllModels: checkAllModels)
            if !ids.isEmpty { query = "nid:" + ids.map(String.init).joined(separator: ",") }
        }
        
        var urlComponents = URLComponents(string: Self.searchCallback)
        urlComponents?.queryItems = [URLQueryItem(name: "query", value: query)]
        
        if let url = urlComponents?.url {
            open(url)
        }
    }
    
    func updateHandlebar(old: String, new: String) {
        guard old != new else { return }
        let prefix = Handlebars.singleGlossaryPrefix
        for index in cardFormats.indices {
            cardFormats[index].fieldMappings = cardFormats[index].fieldMappings.mapValues {
                $0.replacingOccurrences(of: "\(prefix)\(old)}", with: "\(prefix)\(new)}")
                    .replacingOccurrences(of: "\(prefix)\(old)-brief}", with: "\(prefix)\(new)-brief}")
                    .replacingOccurrences(of: "\(prefix)\(old)-no-dictionary}", with: "\(prefix)\(new)-no-dictionary}")
            }
        }
        
        save()
    }
    
    func save() {
        let data = AnkiConfig(
            cardFormats: cardFormats,
            allowDupes: allowDupes,
            disableShowNotes: disableShowNotes,
            compactGlossaries: compactGlossaries,
            embedMedia: embedMedia,
            availableDecks: availableDecks,
            availableNoteTypes: availableNoteTypes,
            selectedGlossaryFallback: selectedGlossaryFallback,
            popupSelectionTextFallback: popupSelectionTextFallback,
            showAllHandlebars: showAllHandlebars,
            duplicateScope: duplicateScope,
            checkAllModels: checkAllModels,
            syncEndpoint: syncEndpoint,
            syncUsername: syncUsername
        )
        
        guard let directory = try? BookStorage.getAppDirectory() else {
            return
        }
        try? BookStorage.save(data, inside: directory, as: Self.ankiConfig)
    }
    
    func autofillFieldMappings(formatId: UUID) {
        guard let index = cardFormats.firstIndex(where: { $0.id == formatId }),
              let noteTypeName = cardFormats[index].selectedNoteType,
              let template = AnkiFieldTemplate.templates.first(where: { $0.noteType == noteTypeName }),
              let noteType = availableNoteTypes.first(where: { $0.name == noteTypeName }),
              !noteType.fields.contains(where: { cardFormats[index].fieldMappings[$0] != nil }) else {
            return
        }
        for field in noteType.fields {
            if let mapping = template.mappings[field] {
                cardFormats[index].fieldMappings[field] = mapping
            }
        }
    }
    
    func addCardFormat() {
        let icon = AnkiCardFormat.icons[0]
        let format = AnkiCardFormat(
            id: UUID(),
            name: "Format \(cardFormats.count + 1)",
            icon: icon,
            selectedDeck: availableDecks.first { $0.caseInsensitiveCompare("Default") != .orderedSame } ?? availableDecks.first,
            selectedNoteType: availableNoteTypes.first?.name,
            fieldMappings: [:],
            tags: AnkiCardFormat.defaultTag
        )
        
        cardFormats.append(format)
        autofillFieldMappings(formatId: format.id)
        save()
    }
    
    func deleteCardFormat(id: UUID) {
        cardFormats.removeAll { $0.id == id }
        save()
    }
    
    private func resetCardFormats() {
        if cardFormats.isEmpty {
            cardFormats = [AnkiCardFormat(
                id: UUID(),
                name: "Default",
                icon: AnkiCardFormat.icons[0],
                selectedDeck: nil,
                selectedNoteType: nil,
                fieldMappings: [:],
                tags: AnkiCardFormat.defaultTag
            )]
        }
        
        let deck = availableDecks.first { $0.caseInsensitiveCompare("Default") != .orderedSame } ?? availableDecks.first
        for index in cardFormats.indices {
            cardFormats[index].selectedDeck = deck
            cardFormats[index].selectedNoteType = availableNoteTypes.first?.name
            cardFormats[index].fieldMappings.removeAll()
            autofillFieldMappings(formatId: cardFormats[index].id)
        }
    }
    
    private func firstFieldWord(format: AnkiCardFormat, resolve: (String) -> String?) -> String? {
        guard let noteTypeName = format.selectedNoteType,
              let noteType = availableNoteTypes.first(where: { $0.name == noteTypeName }),
              let firstField = noteType.fields.first,
              let handlebar = format.fieldMappings[firstField] else {
            return nil
        }
        return resolve(handlebar)
    }
    
    private func firstGlossary(ofCategory category: DictionaryCategory? = nil, singleGlossaries: [String: String]) -> String {
        for dict in DictionaryManager.shared.termDictionaries {
            guard dict.category != .exclude, category == nil || dict.category == category, let glossary = singleGlossaries[dict.index.title] else {
                continue
            }
            return glossary
        }
        return ""
    }
    
    private static let fallbackHandlebars: Set<String> = [
        Handlebars.selectedGlossary.rawValue,
        Handlebars.selectedGlossaryBrief.rawValue,
        Handlebars.selectedGlossaryNoDictionary.rawValue,
        Handlebars.popupSelectionText.rawValue,
    ]
    
    private func resolveFallback(_ fallback: String, note: NoteValues) -> String {
        guard !Self.fallbackHandlebars.contains(fallback) else { return "" }
        return handlebarToValue(handlebar: fallback, note: note)
    }
    
    private func resolveTags(format: AnkiCardFormat, note: NoteValues) -> String {
        format.tags.replacing(Self.handlebarRegex) { match in
            handlebarToValue(handlebar: String(match.0), note: note)
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: "_")
        }
    }
    
    private func handlebarToValue(handlebar: String, note: NoteValues) -> String {
        let context = note.context
        let content = note.content
        let singleGlossaries = note.singleGlossaries
        if handlebar.hasPrefix(Handlebars.singleGlossaryPrefix) {
            let dictName = String(handlebar.dropFirst(Handlebars.singleGlossaryPrefix.count).dropLast())
            if dictName.hasSuffix("-brief") {
                let baseDictName = String(dictName.dropLast("-brief".count))
                return Self.stripGlossaryHeaders(singleGlossaries[baseDictName] ?? "")
            }
            if dictName.hasSuffix("-no-dictionary") {
                let baseDictName = String(dictName.dropLast("-no-dictionary".count))
                return Self.stripDictionaryName(singleGlossaries[baseDictName] ?? "")
            }
            return singleGlossaries[dictName] ?? ""
        } else if let standardHandlebar = Handlebars(rawValue: handlebar) {
            switch standardHandlebar {
            case .expression:
                return content["expression"] ?? ""
            case .reading:
                return content["reading"] ?? ""
            case .furigana:
                return content["furigana"] ?? ""
            case .furiganaPlain:
                return content["furiganaPlain"] ?? ""
            case .glossary:
                return content["glossary"] ?? ""
            case .glossaryBrief:
                return Self.stripGlossaryHeaders(content["glossary"] ?? "")
            case .glossaryNoDictionary:
                return Self.stripDictionaryName(content["glossary"] ?? "")
            case .glossaryFirst:
                return firstGlossary(singleGlossaries: singleGlossaries)
            case .glossaryFirstBrief:
                return Self.stripGlossaryHeaders(firstGlossary(singleGlossaries: singleGlossaries))
            case .glossaryFirstNoDictionary:
                return Self.stripDictionaryName(firstGlossary(singleGlossaries: singleGlossaries))
            case .selectedGlossary:
                return singleGlossaries[content["selectedDictionary"] ?? ""] ?? resolveFallback(selectedGlossaryFallback, note: note)
            case .selectedGlossaryBrief:
                let selected = singleGlossaries[content["selectedDictionary"] ?? ""] ?? resolveFallback(selectedGlossaryFallback, note: note)
                return Self.stripGlossaryHeaders(selected)
            case .selectedGlossaryNoDictionary:
                let selected = singleGlossaries[content["selectedDictionary"] ?? ""] ?? resolveFallback(selectedGlossaryFallback, note: note)
                return Self.stripDictionaryName(selected)
            case .monolingualDefinition:
                return firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries)
            case .monolingualDefinitionBrief:
                return Self.stripGlossaryHeaders(firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries))
            case .monolingualDefinitionNoDictionary:
                return Self.stripDictionaryName(firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries))
            case .bilingualDefinition:
                return firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries)
            case .bilingualDefinitionBrief:
                return Self.stripGlossaryHeaders(firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries))
            case .bilingualDefinitionNoDictionary:
                return Self.stripDictionaryName(firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries))
            case .monolingualDefinitionFallback:
                let primary = firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries)
                return primary.isEmpty ? firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries) : primary
            case .monolingualDefinitionFallbackBrief:
                let primary = firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries)
                return Self.stripGlossaryHeaders(primary.isEmpty ? firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries) : primary)
            case .monolingualDefinitionFallbackNoDictionary:
                let primary = firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries)
                return Self.stripDictionaryName(primary.isEmpty ? firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries) : primary)
            case .bilingualDefinitionFallback:
                let primary = firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries)
                return primary.isEmpty ? firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries) : primary
            case .bilingualDefinitionFallbackBrief:
                let primary = firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries)
                return Self.stripGlossaryHeaders(primary.isEmpty ? firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries) : primary)
            case .bilingualDefinitionFallbackNoDictionary:
                let primary = firstGlossary(ofCategory: .bilingual, singleGlossaries: singleGlossaries)
                return Self.stripDictionaryName(primary.isEmpty ? firstGlossary(ofCategory: .monolingual, singleGlossaries: singleGlossaries) : primary)
            case .frequencies:
                return content["frequenciesHtml"] ?? ""
            case .frequencyHarmonicRank:
                return content["freqHarmonicRank"] ?? ""
            case .pitchPositions:
                return content["pitchPositions"] ?? ""
            case .pitchCategories:
                return content["pitchCategories"] ?? ""
            case .pitchAccentGraphs:
                return content["pitchAccentGraphs"] ?? ""
            case .pitchAccentGraphsFirst:
                return Self.firstPitchAccentGraph(content["pitchAccentGraphs"] ?? "")
            case .sentence:
                let parts = Self.clozeParts(sentence: context.sentence, matched: content["matched"] ?? "", offset: note.clozeOffset)
                return "\(parts.prefix)<b>\(parts.body)</b>\(parts.suffix)"
            case .clozePrefix:
                return Self.clozeParts(sentence: context.sentence, matched: content["matched"] ?? "", offset: note.clozeOffset).prefix
            case .clozeBody:
                return Self.clozeParts(sentence: context.sentence, matched: content["matched"] ?? "", offset: note.clozeOffset).body
            case .clozeSuffix:
                return Self.clozeParts(sentence: context.sentence, matched: content["matched"] ?? "", offset: note.clozeOffset).suffix
            case .documentTitle:
                return context.videoTitle
            case .popupSelectionText:
                let selection = content["popupSelectionText"] ?? ""
                return selection.isEmpty ? resolveFallback(popupSelectionTextFallback, note: note) : selection
            case .screenshot:
                return note.media.screenshot
            case .sentenceAudio:
                return note.media.sentenceAudio
            case .sourceURL:
                return context.sourceURL
            case .timestamp:
                let seconds = Int(context.start)
                return seconds >= 3600
                    ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                    : String(format: "%d:%02d", seconds / 60, seconds % 60)
            case .audio:
                return content["audio"] ?? ""
            }
        }
        return ""
    }
    
    private func load() {
        guard let directory = try? BookStorage.getAppDirectory() else {
            return
        }
        let url = directory.appendingPathComponent(Self.ankiConfig)
        
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(AnkiConfig.self, from: data) else {
            return
        }
        
        allowDupes = config.allowDupes
        disableShowNotes = config.disableShowNotes ?? (UserDefaults.standard.object(forKey: "disableShowNotes") as? Bool ?? false)
        compactGlossaries = config.compactGlossaries ?? false
        embedMedia = config.embedMedia ?? false
        duplicateScope = config.duplicateScope ?? .collection
        checkAllModels = config.checkAllModels ?? false
        syncEndpoint = config.syncEndpoint ?? ""
        syncUsername = config.syncUsername ?? ""
        availableDecks = config.availableDecks
        availableNoteTypes = config.availableNoteTypes
        selectedGlossaryFallback = config.selectedGlossaryFallback ?? ""
        popupSelectionTextFallback = config.popupSelectionTextFallback ?? ""
        showAllHandlebars = config.showAllHandlebars ?? false
        cardFormats = config.cardFormats ?? []
    }
    
    private static func stripGlossaryHeaders(_ html: String) -> String {
        html.replacing(#/(<li data-dictionary="[^"]*">)<i>[^<]*</i> /#) { $0.output.1 }
    }
    
    private static func stripDictionaryName(_ html: String) -> String {
        html.replacing(#/<li data-dictionary="(?<dict>[^"]+)"><i>(?<label>[^<]*)</i> /#) { match in
            let dict = String(match.dict)
            let label = String(match.label)
            let stripped = label.replacingOccurrences(of: ", \(dict))", with: ")")
            if stripped == "(\(dict))" {
                return "<li data-dictionary=\"\(dict)\">"
            }
            return "<li data-dictionary=\"\(dict)\"><i>\(stripped)</i> "
        }
    }
    
    private static func firstPitchAccentGraph(_ html: String) -> String {
        guard let match = html.firstMatch(of: #/<svg\b.*?</svg>/#) else { return "" }
        return String(match.output)
    }
    
    private static func clozeParts(sentence: String, matched: String, offset: Int?) -> (prefix: String, body: String, suffix: String) {
        let range = offset
            .flatMap { Range(NSRange(location: $0, length: matched.utf16.count), in: sentence) }
            .flatMap { sentence[$0] == matched ? $0 : nil } ?? sentence.range(of: matched)
        guard let range else { return (sentence, "", "") }
        return (String(sentence[..<range.lowerBound]), String(sentence[range]), String(sentence[range.upperBound...]))
    }
    
    private func mimeType(for path: String) -> String {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "avif": return "image/avif"
        case "heic": return "image/heic"
        case "svg": return "image/svg+xml"
        default: return "application/octet-stream"
        }
    }
    
}
