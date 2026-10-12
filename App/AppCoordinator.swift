import AppKit
import ConfigModel
import ConfigStore
import MagicTouchRuntime
import Observation
import SystemIntegration
import TouchCore
import TouchScript
import UserNotifications
import os

/// A thin wrapper around ``MagicTouchRuntime`` (docs/02 §3): it adds the menu bar, the HUD,
/// haptics, the first-launch flow and the Live View window, all driven by the runtime's events.
@MainActor
@Observable
final class AppCoordinator {
    /// The working product.
    let runtime: MagicTouchRuntime
    /// The touch source the Live View mirrors.
    let touchSource: any TouchSource
    /// True for 0.5 s after a rule fires (the menu-bar icon flashes).
    private(set) var isFlashing = false
    /// Whether the app launches at login.
    private(set) var launchesAtLogin = false

    @ObservationIgnored private let isUITest: Bool
    @ObservationIgnored private let hud = HUDController()
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var lastStepHaptic = ContinuousClock.now - .seconds(1)
    @ObservationIgnored private var debugSimulationRunning = false
    @ObservationIgnored private let requestsAccessibility: Bool

    private static let didPromptKey = "MTDidPromptAccessibility"

    /// Creates the coordinator. With `--uitest`, a fake touch source and a temporary config
    /// folder replace the hardware and the user's files.
    init(arguments: [String] = CommandLine.arguments) {
        isUITest = arguments.contains("--uitest")
        requestsAccessibility = arguments.contains("--request-accessibility")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        if isUITest {
            let fake = FakeTouchSource.demo(loops: false, autoplay: false)
            let folder = FileManager.default.temporaryDirectory.appending(path: "MagicTouchUITest-\(UUID().uuidString)")
            var options = MagicTouchRuntime.Options.app(version: version, stateStore: nil, source: .touchSource(fake))
            options.configURL = folder.appending(path: "config.json")
            options.logFileURL = nil
            options.statusFileURL = nil
            options.reportsPermissionIssues = false
            runtime = MagicTouchRuntime(options: options)
            touchSource = fake
        } else {
            runtime = MagicTouchRuntime(options: .app(version: version, stateStore: .standard))
            touchSource = runtime.touchSource ?? FakeTouchSource.demo(loops: false, autoplay: false)
        }
    }

    /// Starts the runtime and the first-launch flow.
    func start() {
        runtime.onEvent = { [weak self] event in self?.handle(event) }
        launchesAtLogin = isUITest ? false : LoginItem.isEnabled
        Task {
            await runtime.start()
            runtime.permissions.observeActivation()
            firstLaunch()
        }
    }

    // MARK: Events

    private func handle(_ event: RuntimeEvent) {
        guard case .triggered(let record) = event else { return }
        let settings = runtime.snapshot?.config.settings ?? .init()
        let isStep = record.kind != "discrete"
        if settings.hud.enabled && (!record.dryRun || settings.hud.showDryRun)
            && (record.ok || record.dryRun || settings.hud.showErrors)
        {
            if isStep {
                showLevel(for: record, settings: settings.hud)
            } else {
                hud.show(record, settings: settings.hud)
            }
        }
        if settings.haptics && (!isStep || ContinuousClock.now - lastStepHaptic >= Self.stepHapticInterval) {
            // Continuous steps: at most one tick per step, rate-limited (docs/05 §3).
            lastStepHaptic = .now
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if settings.sound && !isStep { NSSound(named: "Tink")?.play() }
        flash()
    }

    /// The shortest gap between two step haptics.
    private static let stepHapticInterval: Duration = .milliseconds(40)

    /// The continuous HUD: a level bar for volume (read from CoreAudio once the key event has
    /// landed), a step arrow for everything else (docs/07 §8).
    private func showLevel(for record: TriggerRecord, settings: HUDSettings) {
        let rule = runtime.snapshot?.config.rules.first { $0.id == record.ruleID }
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
        guard !isUITest else { return }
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

    /// Handles `magictouch://…` URLs: `request-accessibility`, `reload` and, in Debug builds only,
    /// `debug/simulate` (docs/13 §8). The rest arrive in M5.
    func open(_ url: URL) {
        guard url.scheme == "magictouch" else { return }
        switch url.host() ?? url.path() {
        case "request-accessibility": requestAccessibility()
        case "reload": runtime.reloadConfig()
        case "debug": debugCommand(url)
        default: Log.app.notice("Unknown URL \(url.absoluteString, privacy: .public)")
        }
    }

    /// `magictouch://debug/simulate?…`: plays a simulated gesture through a second engine whose
    /// claim the event tap honors, so `scripts/e2e.sh` can check suppression (docs/13 §8).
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
                    frames: request.frames(), configURL: URL(fileURLWithPath: request.configPath),
                    traits: request.device.traits)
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
        case .none: break
        }
    }

    /// Turns launch at login on or off.
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            Log.app.error("Launch at login: \(String(describing: error), privacy: .public)")
        }
        launchesAtLogin = LoginItem.isEnabled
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
