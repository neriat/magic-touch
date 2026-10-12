import XCTest

/// UI smoke tests (docs/11 §1). With `--uitest` the app uses a fake touch source and a
/// temporary config folder, and never prompts for permissions.
final class LaunchSmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The app launches as a menu-bar agent with no window, and the v1.0 menu lists its items
    /// (docs/07 §0.2).
    @MainActor
    func testMenuBarShowsTheV1Menu() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"]
        app.launch()
        defer { app.terminate() }

        XCTAssertNotEqual(app.state, .notRunning)
        XCTAssertEqual(app.windows.count, 0, "No window should open at launch")

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5), "The menu-bar extra should exist")
        statusItem.click()

        for title in ["Enabled", "Pause", "Recent", "Open Config", "Reload Config", "Live View…", "Quit Magic Touch"] {
            XCTAssertTrue(app.menuItems[title].waitForExistence(timeout: 5), "The menu should list \(title)")
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Live View… opens the frozen M1 trackpad mirror (docs/07 §0.2, docs/08 §2).
    @MainActor
    func testLiveViewShowsTheMirror() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"]
        app.launch()
        defer { app.terminate() }

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        XCTAssertTrue(app.menuItems["Live View…"].waitForExistence(timeout: 5))
        // Clicking an item of a status-item menu is unreliable in XCUITest; the open menu
        // honors the item's key equivalent instead.
        app.typeKey("l", modifierFlags: [.command, .shift])

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "The Live View window should open")
        XCTAssertTrue(
            window.staticTexts["Touch the trackpad"].waitForExistence(timeout: 5),
            "The idle mirror should invite the user to touch the trackpad")
        XCTAssertTrue(window.staticTexts["playground.stats"].exists, "The header should show fps and drops")
    }
}
