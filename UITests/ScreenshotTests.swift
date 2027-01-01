import XCTest

/// Walks the main screens in fixture mode and keeps a screenshot of each.
final class ScreenshotTests: XCTestCase {
    @MainActor func testMainScreens() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-fixture", "-screenshots", "-theme", "Dark", "-hideShorts", "NO"]
        app.launch()

        let video = app.buttons["Play The art of sound"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 20))
        capture(app, "01 Home")

        video.tap()
        let minimize = app.buttons["Minimize"].firstMatch
        XCTAssertTrue(minimize.waitForExistence(timeout: 15))
        let details = app.buttons["panel-video"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        app.buttons["panel-subtitles"].firstMatch.tap()
        capture(app, "02 Watch with subtitles")
        details.tap()
        XCTAssertTrue(app.buttons["watch-title"].firstMatch.waitForExistence(timeout: 10))
        capture(app, "03 Watch")

        // The player controls hide themselves. Tap the picture to bring them back.
        // A tap toggles them, so a mistimed one hides them again. Try a few times.
        for _ in 0..<4 where !minimize.waitForExistence(timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.18)).tap()
        }
        XCTAssertTrue(minimize.waitForExistence(timeout: 5))
        minimize.tap()
        let close = app.buttons["Close player"].firstMatch
        if close.waitForExistence(timeout: 8) { close.tap() }

        app.buttons["Subscriptions"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Subscriptions"].waitForExistence(timeout: 8))
        capture(app, "04 Subscriptions")

        app.buttons["You"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 8))
        capture(app, "05 You")

        let immersion = app.buttons["Immersion"].firstMatch
        XCTAssertTrue(immersion.waitForExistence(timeout: 8))
        for _ in 0..<3 where !immersion.isHittable { app.swipeUp() }
        immersion.tap()
        XCTAssertTrue(app.navigationBars["Immersion"].waitForExistence(timeout: 8))
        capture(app, "06 Immersion settings")

        let anki = app.buttons["AnkiMobile"].firstMatch
        for _ in 0..<3 where !anki.isHittable { app.swipeUp() }
        anki.tap()
        let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Collection'")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 8))
        capture(app, "07 Anki settings")
        collection.tap()
        XCTAssertTrue(app.navigationBars["Collection"].waitForExistence(timeout: 8))
        capture(app, "08 Collection")
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
