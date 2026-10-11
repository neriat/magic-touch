import XCTest

/// UI smoke tests (docs/11 §1).
final class LaunchSmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The app launches as a menu-bar app, and the menu-bar extra opens the main window.
    @MainActor
    func testMenuBarOpensMainWindow() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"]
        app.launch()
        defer { app.terminate() }

        XCTAssertNotEqual(app.state, .notRunning)
        XCTAssertEqual(app.windows.count, 0, "No window should open at launch")

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5), "The menu-bar extra should exist")
        statusItem.click()

        let openItem = app.menuItems["Open Magic Touch…"]
        XCTAssertTrue(openItem.waitForExistence(timeout: 5))
        // Clicking an item of a status-item menu is unreliable in XCUITest; the open menu
        // honors the item's key equivalent instead.
        app.typeKey("o", modifierFlags: .command)

        // The window title follows the selected section, so match the first window.
        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 5), "The main window should open")
        XCTAssertTrue(mainWindow.outlines.staticTexts["Rules"].exists, "The sidebar should list Rules")
    }
}
