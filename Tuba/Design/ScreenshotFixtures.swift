import Foundation

/// Rich sample cards for UITests/ScreenshotTests.swift. Only DEBUG simulator
/// builds launched with both -fixture and -screenshots ever show them.
/// The ids are deliberately not YouTube ids, so nothing is requested.
@MainActor
enum ScreenshotFixtures {
    static var enabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        TubaApp.testing && ProcessInfo.processInfo.arguments.contains("-screenshots")
        #else
        false
        #endif
    }

    static let clips: [Clip] = [
        Clip(id: "fixture", title: "The art of sound", channel: "Tuba", length: "3:12",
             detail: "12K views · 1 hour ago"),
        Clip(id: "shot-ramen", title: "東京の朝ごはん：小さなラーメン屋の一日を追う", channel: "Kitchen Stories",
             length: "14:05", detail: "248K views · 2 days ago"),
        Clip(id: "shot-train", title: "A quiet train ride through the mountains with station announcements",
             channel: "Window Seat", length: "1:02:44", detail: "1.3M views · 3 weeks ago"),
        Clip(id: "shot-study", title: "日本語の聞き取り練習｜ゆっくり話すポッドキャスト", channel: "Slow Japanese",
             length: "22:18", detail: "57K views · 1 month ago"),
        Clip(id: "shot-garden", title: "Building a moss garden from scratch", channel: "Green Corner",
             length: "9:41", detail: "89K views · 2 months ago")
    ]
}
