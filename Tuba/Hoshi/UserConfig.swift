//
//  UserConfig.swift
//  Adapted from Hoshi Reader: the dictionary, popup and audio settings only.
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import CHoshiDicts
import Foundation
import Observation

enum FrequencySortOrder: String, CaseIterable, Codable {
    case auto = "Auto"
    case ascending = "Ascending"
    case descending = "Descending"
    case disabled = "Disabled"

    var usesDictionary: Bool {
        self == .ascending || self == .descending
    }

    var lookupFrequencyOrder: LookupFrequencyOrder {
        switch self {
        case .auto: .Auto
        case .ascending: .Ascending
        case .descending: .Descending
        case .disabled: .Disabled
        }
    }
}

enum AudioPlaybackMode: String, CaseIterable, Codable {
    case interrupt = "interrupt"
    case duck = "duck"
    case mix = "mix"
}

enum CollapseMode: String, CaseIterable, Codable {
    case expandAll = "Expand All"
    case collapseAll = "Collapse All"
    case custom = "Custom"
}

@MainActor
@Observable
final class UserConfig {
    static let shared = UserConfig()

    var scanNonJapaneseText: Bool { didSet { store(scanNonJapaneseText, "scanNonJapaneseText") } }
    var maxResults: Int { didSet { store(maxResults, "maxResults") } }
    var scanLength: Int { didSet { store(scanLength, "scanLength") } }
    var frequencySortOrder: FrequencySortOrder { didSet { store(frequencySortOrder.rawValue, "frequencySortOrder") } }
    var frequencySortDictionary: String { didSet { store(frequencySortDictionary, "frequencySortDictionary") } }
    var collapseMode: CollapseMode { didSet { store(collapseMode.rawValue, "collapseMode") } }
    var expandFirstDictionary: Bool { didSet { store(expandFirstDictionary, "expandFirstDictionary") } }
    var twoColumnLayout: Bool { didSet { store(twoColumnLayout, "twoColumnLayout") } }
    var twoColumnMinWidth: Int { didSet { store(twoColumnMinWidth, "twoColumnMinWidth") } }
    var compactGlossaries: Bool { didSet { store(compactGlossaries, "compactGlossaries") } }
    var showExpressionTags: Bool { didSet { store(showExpressionTags, "showExpressionTags") } }
    var harmonicFrequency: Bool { didSet { store(harmonicFrequency, "harmonicFrequency") } }
    var deduplicatePitchAccents: Bool { didSet { store(deduplicatePitchAccents, "deduplicatePitchAccents") } }
    var compactPitchAccents: Bool { didSet { store(compactPitchAccents, "compactPitchAccents") } }
    var customCSS: String { didSet { store(customCSS, "customCSS") } }

    var popupWidth: Int { didSet { store(popupWidth, "popupWidth") } }
    var popupHeight: Int { didSet { store(popupHeight, "popupHeight") } }
    var popupScale: Double { didSet { store(popupScale, "popupScale") } }
    var popupActionBar: Bool { didSet { store(popupActionBar, "popupActionBar") } }
    var popupDisableTransparency: Bool { didSet { store(popupDisableTransparency, "popupDisableTransparency") } }
    var popupSwipeToDismiss: Bool { didSet { store(popupSwipeToDismiss, "popupSwipeToDismiss") } }
    var popupSwipeThreshold: Int { didSet { store(popupSwipeThreshold, "popupSwipeThreshold") } }

    var audioSources: [AudioSource] {
        didSet {
            if let data = try? JSONEncoder().encode(audioSources) {
                store(data, "audioSources")
            }
        }
    }

    var enableLocalAudio: Bool {
        didSet {
            store(enableLocalAudio, "enableLocalAudio")
            audioSources.removeAll { $0.url == LocalFileServer.localAudioURL }
            if enableLocalAudio {
                audioSources.insert(UserConfig.localAudioSource, at: 0)
            }
            LocalFileServer.shared.setAudioServer(enabled: enableLocalAudio)
        }
    }

    var audioEnableAutoplay: Bool { didSet { store(audioEnableAutoplay, "audioEnableAutoplay") } }
    var audioPlaybackMode: AudioPlaybackMode { didSet { store(audioPlaybackMode.rawValue, "audioPlaybackMode") } }

    var enabledAudioSources: [AudioSource] {
        audioSources.filter { $0.isEnabled }
    }

    static var localAudioSource: AudioSource {
        AudioSource(name: "Local", url: LocalFileServer.localAudioURL, isEnabled: true)
    }

    /// Hoshi Reader's public word-audio endpoint. Words you play are sent to it.
    static var defaultAudioSource: AudioSource {
        AudioSource(
            name: "Default",
            url: "https://hoshi-reader.manhhaoo-do.workers.dev/?term={term}&reading={reading}",
            isEnabled: true,
            isDefault: true
        )
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    private init() {
        let defaults = UserDefaults.standard
        scanNonJapaneseText = defaults.object(forKey: "scanNonJapaneseText") as? Bool ?? true
        maxResults = defaults.object(forKey: "maxResults") as? Int ?? 16
        scanLength = defaults.object(forKey: "scanLength") as? Int ?? 16
        frequencySortOrder = defaults.string(forKey: "frequencySortOrder").flatMap(FrequencySortOrder.init) ?? .auto
        frequencySortDictionary = defaults.string(forKey: "frequencySortDictionary") ?? ""
        collapseMode = defaults.string(forKey: "collapseMode").flatMap(CollapseMode.init) ?? .expandAll
        expandFirstDictionary = defaults.object(forKey: "expandFirstDictionary") as? Bool ?? false
        twoColumnLayout = defaults.object(forKey: "twoColumnLayout") as? Bool ?? false
        twoColumnMinWidth = defaults.object(forKey: "twoColumnMinWidth") as? Int ?? 300
        compactGlossaries = defaults.object(forKey: "compactGlossaries") as? Bool ?? true
        showExpressionTags = defaults.object(forKey: "showExpressionTags") as? Bool ?? false
        harmonicFrequency = defaults.object(forKey: "harmonicFrequency") as? Bool ?? false
        deduplicatePitchAccents = defaults.object(forKey: "deduplicatePitchAccents") as? Bool ?? true
        compactPitchAccents = defaults.object(forKey: "compactPitchAccents") as? Bool ?? true
        customCSS = defaults.string(forKey: "customCSS") ?? ""
        popupWidth = defaults.object(forKey: "popupWidth") as? Int ?? 350
        popupHeight = defaults.object(forKey: "popupHeight") as? Int ?? 310
        popupScale = defaults.object(forKey: "popupScale") as? Double ?? 1.0
        popupActionBar = defaults.object(forKey: "popupActionBar") as? Bool ?? true
        popupDisableTransparency = defaults.object(forKey: "popupDisableTransparency") as? Bool ?? false
        popupSwipeToDismiss = defaults.object(forKey: "popupSwipeToDismiss") as? Bool ?? false
        popupSwipeThreshold = defaults.object(forKey: "popupSwipeThreshold") as? Int ?? 40
        if let data = defaults.data(forKey: "audioSources"),
           let sources = try? JSONDecoder().decode([AudioSource].self, from: data) {
            audioSources = sources
        } else {
            audioSources = [UserConfig.defaultAudioSource]
        }
        enableLocalAudio = defaults.object(forKey: "enableLocalAudio") as? Bool ?? false
        audioEnableAutoplay = defaults.object(forKey: "audioEnableAutoplay") as? Bool ?? false
        audioPlaybackMode = defaults.string(forKey: "audioPlaybackMode").flatMap(AudioPlaybackMode.init) ?? .interrupt
    }
}
