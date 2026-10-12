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

        for title in ["Enabled", "Pause", "Recent", "Open Config", "Reload Config", "Quit Magic Touch"] {
            XCTAssertTrue(app.menuItems[title].waitForExistence(timeout: 5), "The menu should list \(title)")
        }
        app.typeKey(.escape, modifierFlags: [])
    }
}
