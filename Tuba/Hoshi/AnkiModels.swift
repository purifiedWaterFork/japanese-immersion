//
//  Anki.swift
//  Hoshi Reader
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import CoreGraphics

struct AnkiResponse: Decodable {
    let profiles: [NameItem]
    let decks: [NameItem]
    let notetypes: [NoteTypeItem]
    
    struct NameItem: Decodable { let name: String }
    struct NoteTypeItem: Decodable {
        let name: String
        let fields: [NameItem]
    }
}

struct AnkiNoteType: Codable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let fields: [String]
}

struct AnkiCardFormat: Codable, Identifiable {
    let id: UUID
    var name: String
    var icon: String
    var selectedDeck: String?
    var selectedNoteType: String?
    var fieldMappings: [String: String]
    var tags: String
    
    static let defaultTag = "hoshi"
    static let icons = ["plus.square", "plus.square.small", "plus.circle", "plus.circle.small", "plus.diamond", "plus.diamond.small"]
    static let duplicateIcons: [String: String] = [
        "plus.square": "plus.square.on.square",
        "plus.circle": "plus.circle.fill",
        "plus.diamond": "plus.diamond.fill",
    ]
}

struct AnkiConfig: Codable {
    var cardFormats: [AnkiCardFormat]?
    let allowDupes: Bool
    let disableShowNotes: Bool?
    let compactGlossaries: Bool?
    let embedMedia: Bool?
    let availableDecks: [String]
    let availableNoteTypes: [AnkiNoteType]
    let selectedGlossaryFallback: String?
    let popupSelectionTextFallback: String?
    let showAllHandlebars: Bool?
    let duplicateScope: DuplicateScope?
    let checkAllModels: Bool?
    let syncEndpoint: String?
    let syncUsername: String?
}

enum DuplicateScope: String, Codable, CaseIterable {
    case collection
    case deck
    case deckroot
}

struct AnkiSyncAccount: Codable, Equatable {
    let endpoint: URL
    var currentEndpoint: URL
    var username: String
    var hkey: String
}

/// A card mined here that the imported or synced collection doesn't hold yet.
struct AnkiPendingNote: Codable, Equatable {
    let word: String
    let noteType: String
    let deck: String
    let added: Date
}

/// What the app knows about the moment being mined.
struct MiningContext: Sendable {
    var sentence: String
    var videoTitle: String
    var sourceURL: String
    var start: Double
    var end: Double
    var screenshot: Data?
    var sentenceAudio: URL?
}

/// Everything a field template can draw from while one note is built.
struct NoteValues {
    let context: MiningContext
    let clozeOffset: Int?
    let media: (screenshot: String, sentenceAudio: String)
    let content: [String: String]
    let singleGlossaries: [String: String]
}

struct SelectionData {
    let text: String
    let sentence: String
    let rect: CGRect
    var clozeOffset: Int?
}

struct DictionaryMedia: Decodable {
    let dictionary: String
    let path: String
    let filename: String
}

enum Handlebars: String, CaseIterable {
    case expression = "{expression}"
    case reading = "{reading}"
    case furigana = "{furigana}"
    case furiganaPlain = "{furigana-plain}"
    case audio = "{audio}"
    case glossary = "{glossary}"
    case glossaryBrief = "{glossary-brief}"
    case glossaryNoDictionary = "{glossary-no-dictionary}"
    case glossaryFirst = "{glossary-first}"
    case glossaryFirstBrief = "{glossary-first-brief}"
    case glossaryFirstNoDictionary = "{glossary-first-no-dictionary}"
    case monolingualDefinition = "{monolingual-definition}"
    case monolingualDefinitionBrief = "{monolingual-definition-brief}"
    case monolingualDefinitionNoDictionary = "{monolingual-definition-no-dictionary}"
    case bilingualDefinition = "{bilingual-definition}"
    case bilingualDefinitionBrief = "{bilingual-definition-brief}"
    case bilingualDefinitionNoDictionary = "{bilingual-definition-no-dictionary}"
    case monolingualDefinitionFallback = "{monolingual-definition-fallback}"
    case monolingualDefinitionFallbackBrief = "{monolingual-definition-fallback-brief}"
    case monolingualDefinitionFallbackNoDictionary = "{monolingual-definition-fallback-no-dictionary}"
    case bilingualDefinitionFallback = "{bilingual-definition-fallback}"
    case bilingualDefinitionFallbackBrief = "{bilingual-definition-fallback-brief}"
    case bilingualDefinitionFallbackNoDictionary = "{bilingual-definition-fallback-no-dictionary}"
    case selectedGlossary = "{selected-glossary}"
    case selectedGlossaryBrief = "{selected-glossary-brief}"
    case selectedGlossaryNoDictionary = "{selected-glossary-no-dictionary}"
    case popupSelectionText = "{popup-selection-text}"
    case sentence = "{sentence}"
    case clozePrefix = "{cloze-prefix}"
    case clozeBody = "{cloze-body}"
    case clozeSuffix = "{cloze-suffix}"
    case frequencies = "{frequencies}"
    case frequencyHarmonicRank = "{frequency-harmonic-rank}"
    case pitchPositions = "{pitch-accent-positions}"
    case pitchCategories = "{pitch-accent-categories}"
    case pitchAccentGraphs = "{pitch-accent-graphs}"
    case pitchAccentGraphsFirst = "{pitch-accent-graphs-first}"
    case documentTitle = "{document-title}"
    case screenshot = "{screenshot}"
    case sentenceAudio = "{sentence-audio}"
    case sourceURL = "{source-url}"
    case timestamp = "{timestamp}"
    
    static let singleGlossaryPrefix = "{single-glossary-"
    
    static let advanced: Set<Handlebars> = [
        .furigana,
        .glossaryBrief,
        .glossaryNoDictionary,
        .glossaryFirstBrief,
        .glossaryFirstNoDictionary,
        .monolingualDefinition,
        .monolingualDefinitionBrief,
        .monolingualDefinitionNoDictionary,
        .bilingualDefinition,
        .bilingualDefinitionBrief,
        .bilingualDefinitionNoDictionary,
        .monolingualDefinitionFallback,
        .monolingualDefinitionFallbackBrief,
        .monolingualDefinitionFallbackNoDictionary,
        .bilingualDefinitionFallback,
        .bilingualDefinitionFallbackBrief,
        .bilingualDefinitionFallbackNoDictionary,
        .selectedGlossaryBrief,
        .selectedGlossaryNoDictionary,
        .clozePrefix,
        .clozeBody,
        .clozeSuffix,
        .pitchAccentGraphsFirst
    ]
}

struct AnkiFieldTemplate {
    let noteType: String
    let mappings: [String: String]
    
    private static let miscInfo = "{document-title} ({timestamp}) <a href=\"{source-url}\">source</a>"
    
    static let templates: [AnkiFieldTemplate] = [
        AnkiFieldTemplate(noteType: "Lapis", mappings: [
            "Expression": Handlebars.expression.rawValue,
            "ExpressionFurigana": Handlebars.furiganaPlain.rawValue,
            "ExpressionReading": Handlebars.reading.rawValue,
            "ExpressionAudio": Handlebars.audio.rawValue,
            "SelectionText": Handlebars.popupSelectionText.rawValue,
            "MainDefinition": Handlebars.glossaryFirst.rawValue,
            "Sentence": Handlebars.sentence.rawValue,
            "Picture": Handlebars.screenshot.rawValue,
            "Glossary": Handlebars.glossary.rawValue,
            "PitchPosition": Handlebars.pitchPositions.rawValue,
            "PitchCategories": Handlebars.pitchCategories.rawValue,
            "Frequency": Handlebars.frequencies.rawValue,
            "FreqSort": Handlebars.frequencyHarmonicRank.rawValue,
            "SentenceAudio": Handlebars.sentenceAudio.rawValue,
            "MiscInfo": miscInfo,
        ]),
        AnkiFieldTemplate(noteType: "Kiku", mappings: [
            "Expression": Handlebars.expression.rawValue,
            "ExpressionFurigana": Handlebars.furiganaPlain.rawValue,
            "ExpressionReading": Handlebars.reading.rawValue,
            "ExpressionAudio": Handlebars.audio.rawValue,
            "SelectionText": Handlebars.popupSelectionText.rawValue,
            "MainDefinition": Handlebars.glossaryFirst.rawValue,
            "Sentence": Handlebars.sentence.rawValue,
            "Picture": Handlebars.screenshot.rawValue,
            "Glossary": Handlebars.glossary.rawValue,
            "PitchPosition": Handlebars.pitchPositions.rawValue,
            "PitchCategories": Handlebars.pitchCategories.rawValue,
            "Frequency": Handlebars.frequencies.rawValue,
            "FreqSort": Handlebars.frequencyHarmonicRank.rawValue,
            "SentenceAudio": Handlebars.sentenceAudio.rawValue,
            "MiscInfo": miscInfo,
        ]),
        AnkiFieldTemplate(noteType: "Senren", mappings: [
            "word": Handlebars.expression.rawValue,
            "reading": Handlebars.reading.rawValue,
            "sentence": "<span class=\"group\">\(Handlebars.clozePrefix.rawValue)<span class=\"highlight\">\(Handlebars.clozeBody.rawValue)</span>\(Handlebars.clozeSuffix.rawValue)</span>",
            "selectionText": Handlebars.popupSelectionText.rawValue,
            "definition": Handlebars.glossaryFirst.rawValue,
            "wordAudio": Handlebars.audio.rawValue,
            "picture": Handlebars.screenshot.rawValue,
            "glossary": Handlebars.glossary.rawValue,
            "pitchPositions": Handlebars.pitchPositions.rawValue,
            "pitchCategories": Handlebars.pitchCategories.rawValue,
            "frequencies": Handlebars.frequencies.rawValue,
            "freqSort": Handlebars.frequencyHarmonicRank.rawValue,
            "sentenceAudio": Handlebars.sentenceAudio.rawValue,
            "miscInfo": miscInfo,
        ])
    ]
}
