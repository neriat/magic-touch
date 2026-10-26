import ActionKit
import AppKit
import ConfigModel
import ConfigStore
import KeyboardShortcuts
import MagicTouchRuntime
import Observation
import RuleEditing
import SwiftUI
import SystemIntegration
import TouchCore
import TouchScript
import UserNotifications
import os

/// A thin wrapper around ``MagicTouchRuntime`` (docs/02 §3): it adds the menu bar, the HUD,
/// haptics and the first-launch flow, all driven by the runtime's events.
@MainActor
@Observable
final class AppCoordinator {
    /// The working product.
    let runtime: MagicTouchRuntime
    /// Sparkle updates (docs/10 §6).
    let updater: Updater
    /// The rule editor window's state (docs/07 §3).
    let editor: EditorContext
    /// True for 0.5 s after a rule fires (the menu-bar icon flashes).
    private(set) var isFlashing = false
    /// The login item's state (docs/09 §8).
    private(set) var loginItem = LoginItem.State.notRegistered

    /// Whether the app launches at login (approved or waiting for approval).
    var launchesAtLogin: Bool { loginItem == .enabled || loginItem == .requiresApproval }
    /// Whether the onboarding window opens at launch (first launch, or `--uitest-onboarding`).
    let showsOnboardingAtLaunch: Bool
    /// Whether the main window opens at launch: when the menu-bar icon is hidden, launching the
    /// app is the way back to it (docs/06 §2).
    let showsWindowAtLaunch: Bool
    /// Opens a window scene; captured from the first view that appears.
    @ObservationIgnored var openWindowAction: OpenWindowAction?

    @ObservationIgnored let isUITest: Bool
    @ObservationIgnored private let hud = HUDController()
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var lastStepHaptic = ContinuousClock.now - .seconds(1)
    @ObservationIgnored private var debugSimulationRunning = false
    @ObservationIgnored private var approvalTask: Task<Void, Never>?
    @ObservationIgnored private let requestsAccessibility: Bool

    private static let didPromptKey = "MTDidPromptAccessibility"
    /// Set when the onboarding finished or was closed (docs/09 §1.1).
    static let onboardingCompletedKey = "MTOnboardingCompleted"
    /// Set on first launch (no config yet) until the onboarding is completed.
    static let onboardingPendingKey = "MTOnboardingPending"

    /// Creates the coordinator. With `--uitest`, a fake touch source and a temporary config
    /// folder replace the hardware and the user's files.
    init(arguments: [String] = CommandLine.arguments) {
        isUITest = arguments.contains("--uitest")
        requestsAccessibility = arguments.contains("--request-accessibility")
        updater = Updater(enabled: !isUITest)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        if isUITest {
            let fake = FakeTouchSource.demo(loops: false, autoplay: false)
            // The UI tests pass their own folder so they can read the config the editor writes.
            let folder =
                ProcessInfo.processInfo.environment["MT_UITEST_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.temporaryDirectory.appending(path: "MagicTouchUITest-\(UUID().uuidString)")
            var options = MagicTouchRuntime.Options.app(version: version, stateStore: nil, source: .touchSource(fake))
            options.configURL = folder.appending(path: "config.json")
            options.logFileURL = nil
            options.statusFileURL = nil
            options.reportsPermissionIssues = false
            runtime = MagicTouchRuntime(options: options)
        } else {
            var options = MagicTouchRuntime.Options.app(version: version, stateStore: .standard)
            options.loginItemState = { LoginItem.state }
            runtime = MagicTouchRuntime(options: options)
        }
        editor = EditorContext(model: RuleEditorModel(store: runtime.config), runtime: runtime)
        let configURL = runtime.options.configURL
        if isUITest {
            showsOnboardingAtLaunch = arguments.contains("--uitest-onboarding")
        } else {
            let defaults = UserDefaults.standard
            if !FileManager.default.fileExists(atPath: configURL.path),
                !defaults.bool(forKey: Self.onboardingCompletedKey)
            {
                defaults.set(true, forKey: Self.onboardingPendingKey)
            }
            showsOnboardingAtLaunch =
                defaults.bool(forKey: Self.onboardingPendingKey) && !defaults.bool(forKey: Self.onboardingCompletedKey)
        }
        let settings = (try? Data(contentsOf: configURL)).flatMap { try? ConfigLoader.load(data: $0) }?.config.settings
        showsWindowAtLaunch = !(settings?.showMenuBarIcon ?? true)
    }

    /// Starts the runtime and the first-launch flow.
    func start() {
        runtime.onEvent = { [weak self] event in self?.handle(event) }
        KeyboardShortcuts.onKeyUp(for: .toggleMagicTouch) { [weak self] in
            guard let self else { return }
            self.runtime.setEnabled(!self.runtime.isEnabled)
        }
        loginItem = isUITest ? .notRegistered : LoginItem.state
        if loginItem == .requiresApproval { watchApproval() }
        Task {
            await runtime.start()
            runtime.permissions.observeActivation()
            firstLaunch()
        }
    }

    // MARK: Events

    private func handle(_ event: RuntimeEvent) {
        if case .configLoaded = event {
            editor.model.refresh()
            WindowPolicy.setKeepsDockIcon(runtime.snapshot?.config.settings.showDockIcon ?? false)
        }
        guard case .triggered(let record) = event else { return }
        editor.fired(record.ruleID)
        let settings = runtime.snapshot?.config.settings ?? .init()
        let rule = runtime.snapshot?.config.rules.first { $0.id == record.ruleID }
        // The rule's feedback override wins; otherwise skip our HUD where macOS shows its own (docs/05 §3).
        let feedback = FeedbackPolicy.effective(settings: settings, override: rule?.feedback, action: rule?.action)
        let isStep = record.kind != "discrete"
        if feedback.hud && (!record.dryRun || settings.hud.showDryRun)
            && (record.ok || record.dryRun || settings.hud.showErrors)
        {
            if isStep {
                showLevel(for: record, rule: rule, settings: settings.hud)
            } else {
                hud.show(record, settings: settings.hud)
            }
        }
        if feedback.haptic && (!isStep || ContinuousClock.now - lastStepHaptic >= Self.stepHapticInterval) {
            // Continuous steps: at most one tick per step, rate-limited (docs/05 §3).
            lastStepHaptic = .now
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if feedback.sound && !isStep { NSSound(named: "Tink")?.play() }
        flash()
    }

    /// The shortest gap between two step haptics.
    private static let stepHapticInterval: Duration = .milliseconds(40)

    /// The continuous HUD: a level bar for volume (read from CoreAudio once the key event has
    /// landed), a step arrow for everything else (docs/07 §8). Volume rules only get here when
    /// their `feedback.hud` override turns our HUD back on.
    private func showLevel(for record: TriggerRecord, rule: Rule?, settings: HUDSettings) {
        let up = !record.kind.contains("-")
        var readsVolume = false
        if case .adjust(.volume, _, _) = rule?.action { readsVolume = true }
        guard readsVolume, !record.dryRun else {
            hud.showLevel(name: record.ruleName, symbol: up ? "arrow.up" : "arrow.down", level: nil, settings: settings)
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            let level = SystemVolume.read()
            let symbol = (level ?? 1) <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill"
            self?.hud.showLevel(name: record.ruleName, symbol: symbol, level: level, settings: settings)
        }
    }

    private func flash() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        isFlashing = true
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.isFlashing = false
        }
    }

    // MARK: First launch (docs/09 §1.1)

    private func firstLaunch() {
        // The onboarding window asks for Accessibility itself and replaces the notification.
        guard !isUITest, !showsOnboardingAtLaunch else { return }
        let defaults = UserDefaults.standard
        let neverPrompted = !defaults.bool(forKey: Self.didPromptKey)
        if requestsAccessibility || (!runtime.permissions.isAccessibilityGranted && neverPrompted) {
            requestAccessibility()
        }
        if runtime.createdDefaultConfig { postWelcomeNotification() }
    }

    /// Shows the system Accessibility prompt (from first launch, `--request-accessibility` or
    /// `magictouch://request-accessibility`, which `mtctl doctor --fix` uses).
    func requestAccessibility() {
        UserDefaults.standard.set(true, forKey: Self.didPromptKey)
        runtime.activity.write("STATE", "Requesting Accessibility (system prompt)")
        runtime.permissions.promptForAccessibility()
    }

    private func postWelcomeNotification() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Magic Touch is running")
            content.body = String(localized: "Edit your gestures in config.json.")
            try? await center.add(UNNotificationRequest(identifier: "welcome", content: content, trigger: nil))
        }
    }

    /// Handles `magictouch://…` URLs (docs/09 §9): `toggle`, `pause?minutes=N`, `resume`,
    /// `reload`, `request-accessibility` and, in Debug builds only, `debug/simulate` (docs/13 §9).
    func open(_ url: URL) {
        if url.isFileURL {
            guard url.pathExtension.lowercased() == RuleTransfer.fileExtension else { return }
            Log.app.info("Import \(url.path, privacy: .public)")
            editor.beginImport(url)
            openWindow("main")
            return
        }
        let command = URLCommand(url: url)
        Log.app.info("URL \(url.absoluteString, privacy: .public)")
        switch command {
        case .requestAccessibility: requestAccessibility()
        case .debug(let url): debugCommand(url)
        default: runtime.perform(command)
        }
    }

    /// `magictouch://debug/simulate?…`: plays a simulated gesture through a second engine whose
    /// claim the event tap honors, so `scripts/e2e.sh` can check suppression (docs/13 §9).
    /// Release builds ignore it.
    private func debugCommand(_ url: URL) {
        #if DEBUG
            guard let request = DebugSimulationRequest(url: url) else {
                Log.app.notice("Invalid debug URL \(url.absoluteString, privacy: .public)")
                return
            }
            guard !debugSimulationRunning else { return }
            debugSimulationRunning = true
            Task {
                _ = await runtime.runDebugSimulation(
                    inputs: request.inputs(), configURL: URL(fileURLWithPath: request.configPath),
                    traits: request.device.traits, frontmost: request.frontmost)
                debugSimulationRunning = false
            }
        #else
            Log.app.notice("Debug URLs are disabled in Release builds")
        #endif
    }

    // MARK: Menu actions

    /// Opens config.json in the default JSON editor.
    func openConfig() {
        NSWorkspace.shared.open(runtime.options.configURL)
    }

    /// Selects config.json in Finder.
    func revealConfig() {
        NSWorkspace.shared.activateFileViewerSelecting([runtime.options.configURL])
    }

    /// Opens the log in Console.
    func showLog() {
        guard let log = runtime.options.logFileURL else { return }
        let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
        NSWorkspace.shared.open([log], withApplicationAt: console, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Runs an issue's fix.
    func fix(_ issue: Issue) {
        switch issue.fix {
        case .openAccessibilitySettings: PermissionCenter.openAccessibilitySettings()
        case .openTrackpadSettings: PermissionCenter.openTrackpadSettings()
        case .openConfig: openConfig()
        case .openLog: showLog()
        case .relaunch: relaunch()
        case .openInputMonitoringSettings: PermissionCenter.openInputMonitoringSettings()
        case .openLoginItems: LoginItem.openSystemSettings()
        case .none: break
        }
    }

    /// Turns launch at login on or off (docs/09 §8). When macOS wants the user's approval, the
    /// menu says so and offers System Settings ▸ General ▸ Login Items.
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            Log.app.error("Launch at login: \(String(describing: error), privacy: .public)")
            runtime.activity.write("STATE", "Launch at login could not be changed: \(error.localizedDescription)")
        }
        refreshLoginItem()
        runtime.activity.write("STATE", "Launch at login: \(loginItem.summary)")
        if loginItem == .requiresApproval {
            LoginItem.openSystemSettings()
            watchApproval()
        }
    }

    /// While the login item waits for approval, re-reads it every 3 s (for up to 10 minutes).
    private func watchApproval() {
        approvalTask?.cancel()
        approvalTask = Task { [weak self] in
            for _ in 0..<200 {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                self.refreshLoginItem()
                if self.loginItem != .requiresApproval {
                    self.runtime.activity.write("STATE", "Launch at login: \(self.loginItem.summary)")
                    return
                }
            }
        }
    }

    /// Re-reads the login item (the user may approve it in System Settings at any time).
    func refreshLoginItem() {
        guard !isUITest else { return }
        loginItem = LoginItem.state
    }

    /// Opens System Settings ▸ General ▸ Login Items.
    func openLoginItems() {
        LoginItem.openSystemSettings()
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}

/// Opens config.json when the welcome notification is clicked (docs/07 §0.4).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run { _ = NSWorkspace.shared.open(ConfigStore.defaultURL) }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner]
    }
}
