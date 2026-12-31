import UIKit

@MainActor
enum HoshiIntegration {
    private static var observer: NSObjectProtocol?

    /// True from the moment the app hands off to AnkiMobile until shortly after it returns,
    /// so playback code can tell an Anki round trip apart from the user leaving.
    static var isLeavingForAnki = false {
        didSet {
            guard isLeavingForAnki, observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    isLeavingForAnki = false
                }
            }
        }
    }

    /// Handles AnkiMobile's x-callback URLs. Returns false for any other URL.
    static func handle(_ url: URL) -> Bool {
        guard url.scheme == "immersion" else { return false }
        switch url.host() {
        case "ankiFetch":
            AnkiManager.shared.fetch()
        case "ankiSuccess":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            if let id = items?.first(where: { $0.name == "id" })?.value.flatMap(UUID.init(uuidString:)) {
                AnkiQueue.shared.succeeded(id: id)
            }
        default:
            return false
        }
        return true
    }
}
