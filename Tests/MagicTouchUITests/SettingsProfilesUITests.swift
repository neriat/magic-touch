import XCTest

/// G5 smoke tests (docs/07 §5–§7): Settings and Profiles write config.json, and the onboarding
/// window opens on a first-launch flag. CI only: they need UI automation.
final class SettingsProfilesUITests: XCTestCase {
    private var folder: URL!  // swiftlint:disable:this implicitly_unwrapped_optional
    private var configURL: URL { folder.appending(path: "config.json") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appending(path: "MagicTouchG5UITest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Settings ▸ Gestures: typing a threshold writes `settings.thresholds`; Feedback ▸ Haptic
    /// feedback writes `settings.haptics`.
    @MainActor
    func testChangingAThresholdInSettingsWritesConfigJSON() throws {
        let app = launch()
        defer { app.terminate() }
        try openEditor(app)

        // View ▸ Settings (⌘4), then the Gestures pane.
        app.typeKey("4", modifierFlags: .command)
        try click("settingsPane-gestures", in: app)
        let field = app.textFields["threshold-swipeMinDistance"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The Gestures pane should list the swipe distance")
        keepScreenshot("G5 1 gestures pane", app)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("20\r")
        XCTAssertTrue(
            waitFor {
                self.settings()?["thresholds"].flatMap { $0 as? [String: Any] }?["swipeMinDistance"] as? Double == 0.2
            },
            "The threshold should be saved: \(String(describing: settings()?["thresholds"]))")
        keepScreenshot("G5 2 threshold saved", app)

        try click("settingsPane-feedback", in: app)
        // A Toggle in a grouped Form is a switch on macOS 26.
        let haptics = app.descendants(matching: .any).matching(identifier: "haptics").firstMatch
        XCTAssertTrue(haptics.waitForExistence(timeout: 5), "The Feedback pane should show Haptic feedback")
        haptics.click()
        XCTAssertTrue(waitFor { self.settings()?["haptics"] as? Bool == false }, "Haptics should be saved off")
        keepScreenshot("G5 3 feedback pane", app)

        try click("settingsPane-permissions", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "permission-accessibility").firstMatch
                .waitForExistence(timeout: 5), "The Permissions pane shows the Accessibility card")
        keepScreenshot("G5 4 permissions pane", app)
    }

    /// Profiles: New Profile, "Only in these apps", add Safari by bundle ID.
    @MainActor
    func testCreatingAnAppScopedProfileWritesConfigJSON() throws {
        let app = launch()
        defer { app.terminate() }
        try openEditor(app)

        // View ▸ Profiles (⌘3).
        app.typeKey("3", modifierFlags: .command)
        let add = app.buttons["addProfile"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "The Profiles screen should show New Profile")
        add.click()
        XCTAssertTrue(waitFor { self.profile(named: "Profile 1") != nil }, "New Profile should add Profile 1")
        keepScreenshot("G5 5 new profile", app)

        let scope = app.popUpButtons["profileScope"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 5), "The profile editor should show its scope")
        scope.click()
        let only = app.menuItems["Only in these apps"].firstMatch
        XCTAssertTrue(only.waitForExistence(timeout: 5))
        only.click()
        XCTAssertTrue(
            waitFor { (self.profile(named: "Profile 1")?["scope"] as? [String: Any])?["type"] as? String == "apps" },
            "The scope should be saved")

        let bundleID = app.textFields["profileBundleID"].firstMatch
        XCTAssertTrue(bundleID.waitForExistence(timeout: 5))
        bundleID.click()
        bundleID.typeText("com.apple.Safari\r")
        XCTAssertTrue(
            waitFor {
                let scope = self.profile(named: "Profile 1")?["scope"] as? [String: Any]
                return scope?["include"] as? [String] == ["com.apple.Safari"]
            }, "Safari should be added: \(String(describing: profile(named: "Profile 1")))")
        keepScreenshot("G5 6 app-scoped profile", app)
    }

    /// `--uitest-onboarding` opens the onboarding window at launch, as a first launch does.
    @MainActor
    func testOnboardingWindowAppearsOnFirstLaunch() throws {
        let app = launch(extra: ["--uitest-onboarding"])
        defer { app.terminate() }
        let window = app.windows["onboarding"]
        XCTAssertTrue(window.waitForExistence(timeout: 10), "The onboarding window should open")
        keepScreenshot("G5 7 onboarding welcome", app, window: window)
        let next = app.buttons["onboardingContinue"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.click()
        // Accessibility is not granted in CI: Skip for Now goes on.
        let skip = app.buttons["onboardingSkip"].firstMatch
        if skip.waitForExistence(timeout: 3) { skip.click() } else { next.click() }
        keepScreenshot("G5 8 onboarding input monitoring", app, window: window)
        for _ in 0..<2 {
            if skip.waitForExistence(timeout: 2) { skip.click() } else { next.click() }
        }
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "starter-Middle Click").firstMatch
                .waitForExistence(timeout: 5), "The Starter Pack checklist should list Middle Click")
        keepScreenshot("G5 9 onboarding starter pack", app, window: window)
        next.click()
        XCTAssertTrue(app.buttons["onboardingDone"].firstMatch.waitForExistence(timeout: 5), "The last page has Done")
        keepScreenshot("G5 10 onboarding done", app, window: window)
    }

    // MARK: Helpers

    @MainActor
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest"] + extra
        app.launchEnvironment["MT_UITEST_CONFIG_DIR"] = folder.path
        app.launch()
        XCTAssertTrue(waitFor { FileManager.default.fileExists(atPath: self.configURL.path) }, "config.json")
        return app
    }

    /// Opens the editor window from the status menu.
    @MainActor
    private func openEditor(_ app: XCUIApplication) throws {
        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.click()
        let items = app.menuItems.matching(identifier: "Edit Rules…")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5), "The menu should offer Edit Rules…")
        let editRules = try XCTUnwrap(items.allElementsBoundByIndex.first { $0.isHittable })
        editRules.click()
        XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 10), "The editor window should open")
    }

    @MainActor
    private func click(_ identifier: String, in app: XCUIApplication) throws {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(identifier) should exist")
        element.click()
    }

    @MainActor
    private func keepScreenshot(_ name: String, _ app: XCUIApplication, window: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: (window ?? app.windows["main"]).screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func config() -> [String: Any]? {
        guard let data = try? Data(contentsOf: configURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func settings() -> [String: Any]? {
        config()?["settings"] as? [String: Any]
    }

    private func profile(named name: String) -> [String: Any]? {
        (config()?["profiles"] as? [[String: Any]])?.first { $0["name"] as? String == name }
    }

    private func waitFor(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }
}
