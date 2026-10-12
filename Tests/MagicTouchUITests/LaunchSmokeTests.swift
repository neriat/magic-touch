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

    /// The Playground shows the trackpad mirror with the idle hint (docs/08 §2).
    @MainActor
    func testPlaygroundShowsTheMirror() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"]
        app.launch()
        defer { app.terminate() }

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        XCTAssertTrue(app.menuItems["Open Magic Touch…"].waitForExistence(timeout: 5))
        app.typeKey("o", modifierFlags: .command)

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 5))
        let playground = mainWindow.outlines.staticTexts["Playground"]
        XCTAssertTrue(playground.waitForExistence(timeout: 5))
        playground.click()

        XCTAssertTrue(
            mainWindow.staticTexts["Touch the trackpad"].waitForExistence(timeout: 5),
            "The idle mirror should invite the user to touch the trackpad")
        XCTAssertTrue(mainWindow.staticTexts["playground.stats"].exists, "The header should show fps and drops")
    }
}
