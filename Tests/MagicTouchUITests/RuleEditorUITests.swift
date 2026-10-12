import XCTest

/// The rule editor smoke test (docs/07 §3, G1): open the window from the menu, create a rule,
/// change its fingers, gesture and action, and find the result in config.json.
final class RuleEditorUITests: XCTestCase {
    private var folder: URL!  // swiftlint:disable:this implicitly_unwrapped_optional
    private var configURL: URL { folder.appending(path: "config.json") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appending(path: "MagicTouchEditorUITest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    func testCreatingAndEditingARuleWritesConfigJSON() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"]
        app.launchEnvironment["MT_UITEST_CONFIG_DIR"] = folder.path
        app.launch()
        defer { app.terminate() }

        // The default config is written at launch.
        XCTAssertTrue(waitFor { FileManager.default.fileExists(atPath: self.configURL.path) }, "config.json")
        let before = try rules().count

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        // The main menu has an "Edit Rules…" item too (⌘,); click the one in the open status menu.
        let items = app.menuItems.matching(identifier: "Edit Rules…")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5), "The menu should offer Edit Rules…")
        let editRules = try XCTUnwrap(
            items.allElementsBoundByIndex.first { $0.isHittable }, "Edit Rules… should be visible in the status menu")
        editRules.click()
        // The window's title follows the selected column ("Rules"); its identifier is the scene's.
        XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 10), "The editor window should open")
        keepScreenshot("1 window", app)

        let newRule = app.buttons["newRule"].firstMatch
        XCTAssertTrue(newRule.waitForExistence(timeout: 5))
        newRule.click()
        XCTAssertTrue(waitFor { (try? self.rules().count) == before + 1 }, "New Rule should add a rule")
        let created = try XCTUnwrap(rules().last)
        XCTAssertEqual(created["dryRun"] as? Bool, true, "A new rule starts in dry run")
        keepScreenshot("2 new rule", app)

        try pick(fingers: 4, in: app)
        XCTAssertTrue(waitFor { self.lastTrigger()?["fingers"] as? Int == 4 }, "Fingers should be saved")

        try choose("Swipe", in: app.popUpButtons["gesture"].firstMatch, app: app)
        XCTAssertTrue(
            waitFor { (self.lastTrigger()?["gesture"] as? [String: Any])?["type"] as? String == "swipe" },
            "The gesture should be saved")

        try choose("System Command", in: app.popUpButtons["actionKind"].firstMatch, app: app)
        XCTAssertTrue(
            waitFor {
                let action = (try? self.rules().last)?["action"] as? [String: Any]
                return action?["type"] as? String == "system" && action?["command"] as? String == "missionControl"
            }, "The action should be saved")
        let rule = try XCTUnwrap(rules().last)
        XCTAssertEqual(rule["name"] as? String, "4-finger swipe up → Mission Control", "The name follows the rule")
        keepScreenshot("3 edited rule", app)

        // Test This Rule (⌘T) plays the gesture through the engine in dry run.
        app.typeKey("t", modifierFlags: .command)
        let result = app.descendants(matching: .any).matching(identifier: "testResult").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Test This Rule should show its outcome")
        keepScreenshot("4 tested", app)
    }

    // MARK: Helpers

    /// Keeps a screenshot of the editor window in the result bundle (the CI artifact), for review.
    @MainActor
    private func keepScreenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func rules() throws -> [[String: Any]] {
        let data = try Data(contentsOf: configURL)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["rules"] as? [[String: Any]] ?? []
    }

    private func lastTrigger() -> [String: Any]? {
        (try? rules().last)?["trigger"] as? [String: Any]
    }

    private func waitFor(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    private func pick(fingers: Int, in app: XCUIApplication) throws {
        let control = app.descendants(matching: .any).matching(identifier: "fingers").firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5), "The fingers control should exist")
        let candidates = [
            control.radioButtons["\(fingers)"], control.radioButtons["\(fingers) fingers"],
            control.buttons["\(fingers)"],
            control.buttons["\(fingers) fingers"],
        ]
        let segment = try XCTUnwrap(candidates.first { $0.exists }, "No segment for \(fingers) fingers")
        segment.click()
    }

    @MainActor
    private func choose(_ title: String, in popUp: XCUIElement, app: XCUIApplication) throws {
        XCTAssertTrue(popUp.waitForExistence(timeout: 5), "The menu \(popUp) should exist")
        popUp.click()
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The menu should list \(title)")
        item.click()
    }
}
