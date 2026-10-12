import ActionKit
import ConfigModel
import Foundation
import GestureEngine
import SystemIntegration
import Testing
import TouchCore
import TouchScript

@testable import MagicTouchRuntime

// MARK: - Fakes (M5)

@MainActor
private final class Permissions: PermissionReading {
    var isAccessibilityTrusted = true
    var isSecureInputEnabled = false
}

@MainActor
private final class IdleWorkspace: WorkspaceService {
    func openApp(_ bundleID: String, toggle: Bool) async throws -> String { "launched \(bundleID)" }
    func open(_ url: URL) async throws {}
    func openFile(_ path: String, withApp bundleID: String?) async throws {}
    func frontmostBundleID() -> String? { nil }
    func appExists(_ bundleID: String) -> Bool { true }
}

private final class IdleScripts: ScriptRunner {
    func runShell(_ command: String, shell: String, timeout: Duration, environment: [String: String]) async
        -> ScriptResult
    { ScriptResult(exitCode: 0) }
    func runAppleScript(_ source: String) async -> ScriptResult { ScriptResult(exitCode: 0) }
    func runShortcut(_ name: String) async -> ScriptResult { ScriptResult(exitCode: 0) }
}

@MainActor
private final class IdleWindows: WindowManager {
    func perform(_ command: WindowCommand) throws -> String { command.rawValue }
}

@MainActor
private final class IdleSystem: SystemCommandService {
    func perform(_ command: SystemCommand) async throws -> String { command.name }
}

@MainActor
private final class Rig {
    let folder: URL
    let configURL: URL
    let logURL: URL
    let statusURL: URL
    let poster = RecordingEventPoster()
    let permissions = Permissions()

    init(config: String) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "mt-m5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        configURL = folder.appending(path: "config.json")
        logURL = folder.appending(path: "magictouch.log")
        statusURL = folder.appending(path: "status.json")
        try Data(config.utf8).write(to: configURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func runtime(
        frontmost: String? = "com.apple.TextEdit", systemGestures: [SystemGesture] = [],
        stateStore: UserDefaults? = nil
    ) -> MagicTouchRuntime {
        let services = MagicTouchRuntime.Services(
            poster: poster, workspace: IdleWorkspace(), scripts: IdleScripts(), windows: IdleWindows(),
            system: IdleSystem(), permissions: permissions)
        var options = MagicTouchRuntime.Options(
            configURL: configURL, source: .manual, execute: true, logFileURL: logURL, statusFileURL: statusURL,
            frontmostOverride: frontmost, stateStore: stateStore)
        options.systemGestures = { systemGestures }
        options.loginItemState = { .requiresApproval }
        return MagicTouchRuntime(options: options, services: services)
    }

    var log: String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }
}

private let profileRules = """
    {"schemaVersion": 1,
     "profiles": [
       {"name": "Safari", "scope": {"type": "apps", "include": ["com.apple.Safari"]}},
       {"name": "Games", "scope": {"type": "disableIn", "apps": ["com.example.game"]}}
     ],
     "rules": [
      {"name": "Middle Click", "trigger": {"fingers": 3, "gesture": "tap"},
       "action": {"type": "mouseClick", "button": "middle"}},
      {"name": "Close Tab", "trigger": {"fingers": 4, "gesture": "tap"},
       "action": {"type": "keyShortcut", "keys": "cmd+w"}},
      {"name": "Safari Close Tab", "profile": "Safari", "trigger": {"fingers": 4, "gesture": "tap"},
       "action": {"type": "keyShortcut", "keys": "cmd+shift+w"}}
    ]}
    """

private func frames(_ phrase: String, shift: Double = 0) throws -> [TouchFrame] {
    try GesturePhrase(parsing: phrase).script(start: (0.5, 0.5)).frames().map {
        TouchFrame(
            deviceID: $0.deviceID, timestamp: $0.timestamp + shift, frameNumber: $0.frameNumber, touches: $0.touches)
    }
}

/// Plays `phrase` and returns the rules that fired.
@MainActor
private func fired(_ runtime: MagicTouchRuntime, _ phrase: String, shift: Double = 0) async throws -> [String] {
    var names: [String] = []
    runtime.onEvent = { if case .triggered(let record) = $0 { names.append(record.ruleName) } }
    await runtime.play(try frames(phrase, shift: shift))
    runtime.onEvent = nil
    return names
}

// MARK: - URL scheme (docs/09 §9)

@Suite("URL commands")
struct URLCommandTests {
    @Test(arguments: [
        ("magictouch://toggle", URLCommand.toggle),
        ("magictouch://pause?minutes=1", .pause(minutes: 1)),
        ("magictouch://pause?minutes=90", .pause(minutes: 90)),
        ("magictouch://pause", .pause(minutes: 15)),
        ("MagicTouch://Resume", .resume),
        ("magictouch://reload", .reload),
        ("magictouch://request-accessibility", .requestAccessibility),
    ])
    func parses(_ text: String, _ expected: URLCommand) throws {
        #expect(URLCommand(url: try #require(URL(string: text))) == expected)
    }

    @Test(arguments: [
        "magictouch://pause?minutes=0", "magictouch://pause?minutes=abc", "magictouch://pause?minutes=1441",
        "magictouch://playground", "https://example.com/toggle",
    ])
    func rejects(_ text: String) throws {
        guard case .invalid = URLCommand(url: try #require(URL(string: text))) else {
            Issue.record("\(text) should be invalid")
            return
        }
    }

    @Test func debugURLsAreKeptForTheApp() throws {
        let url = try #require(URL(string: "magictouch://debug/simulate?gesture=3-finger%20tap&config=/tmp/x.json"))
        #expect(URLCommand(url: url) == .debug(url))
    }
}

// MARK: - Pause (menu and URL scheme)

@Test @MainActor func pauseURLStopsGesturesAndResumeBringsThemBack() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    #expect(runtime.perform(URLCommand(url: try #require(URL(string: "magictouch://pause?minutes=1")))))
    #expect(runtime.isPaused)
    let until = try #require(runtime.pausedUntil)
    #expect(abs(until.timeIntervalSinceNow - 60) < 2)
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await fired(runtime, "3-finger tap").isEmpty)
    runtime.writeStatusNow()
    let status = try RuntimeStatus.read(from: rig.statusURL)
    #expect(status.paused && status.pausedUntil != nil)
    #expect(rig.log.contains("STATE   Paused until"))

    runtime.perform(.resume)
    #expect(!runtime.isPaused && runtime.pausedUntil == nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await fired(runtime, "3-finger tap", shift: 10) == ["Middle Click"])
    #expect(rig.log.contains("STATE   Resumed"))
    runtime.stop()
}

@Test @MainActor func pauseTimerEndsThePauseByItself() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    runtime.pause(until: Date().addingTimeInterval(0.3))
    #expect(runtime.isPaused)
    for _ in 0..<50 where runtime.pausedUntil != nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(runtime.pausedUntil == nil && !runtime.isPaused)
    #expect(rig.log.contains("STATE   Resumed"))
    runtime.stop()
}

@Test @MainActor func pauseSurvivesARelaunchUntilItEnds() async throws {
    let rig = try Rig(config: profileRules)
    let defaults = try #require(UserDefaults(suiteName: "mt-m5-\(UUID().uuidString)"))
    let first = rig.runtime(stateStore: defaults)
    await first.start()
    first.perform(.pause(minutes: 5))
    first.stop()
    let second = rig.runtime(stateStore: defaults)
    #expect(second.isPaused)
    #expect(second.pausedUntil.map { $0.timeIntervalSinceNow > 290 } == true)
    second.perform(.resume)
    #expect(!second.isPaused)
}

@Test @MainActor func toggleFlipsTheGlobalSwitch() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    runtime.perform(.toggle)
    #expect(!runtime.isEnabled)
    runtime.perform(.toggle)
    #expect(runtime.isEnabled)
    runtime.stop()
}

// MARK: - Profiles

@Test @MainActor func safariRuleShadowsTheGlobalOneOnlyInSafari() async throws {
    let rig = try Rig(config: profileRules)
    let inSafari = rig.runtime(frontmost: "com.apple.Safari")
    await inSafari.start()
    #expect(inSafari.profileActivity.active == ["Safari", "Default", "Games"])
    #expect(try await fired(inSafari, "4-finger tap") == ["Safari Close Tab"])
    inSafari.stop()

    let elsewhere = rig.runtime(frontmost: "com.apple.TextEdit")
    await elsewhere.start()
    #expect(try await fired(elsewhere, "4-finger tap") == ["Close Tab"])
    elsewhere.writeStatusNow()
    let status = try RuntimeStatus.read(from: rig.statusURL)
    #expect(status.frontmost == "com.apple.TextEdit")
    #expect(status.profiles?.active == ["Default", "Games"])
    #expect(status.loginItem == "requiresApproval")
    elsewhere.stop()
}

@Test @MainActor func disableInAppsBlocksEveryRule() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime(frontmost: "com.example.game")
    await runtime.start()
    #expect(runtime.profileActivity.disabledBy == "Games")
    #expect(try await fired(runtime, "3-finger tap").isEmpty)
    #expect(try await fired(runtime, "4-finger tap", shift: 10).isEmpty)
    #expect(rig.log.contains("Profiles for com.example.game: none — gestures are off in this app"))
    runtime.stop()
}

// MARK: - Secure Input (docs/09 §5)

@Test @MainActor func secureInputSkipsKeyActionsAndLogsIt() async throws {
    let rig = try Rig(config: profileRules)
    rig.permissions.isSecureInputEnabled = true
    let runtime = rig.runtime()
    var records: [TriggerRecord] = []
    await runtime.start()
    runtime.onEvent = { if case .triggered(let record) = $0 { records.append(record) } }
    await runtime.play(try frames("4-finger tap"))
    await runtime.play(try frames("3-finger tap", shift: 10))
    #expect(records.map(\.ruleName) == ["Close Tab", "Middle Click"])
    #expect(records.first?.ok == false)
    #expect(records.first?.result.contains("Secure Input") == true)
    // The key press was never posted; the click (not a key) was.
    #expect(
        rig.poster.events.map(\.description) == ["otherMouseDown button=2 click=1", "otherMouseUp button=2 click=1"])
    #expect(rig.log.contains("\"Close Tab\"") && rig.log.contains("Secure Input is on"))
    runtime.stop()
}

// MARK: - System events (docs/09 §6)

@Test @MainActor func screenLockAndUserSwitchSuspendTheEngine() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    runtime.handleSystemEvent(.screenLocked)
    #expect(runtime.suspensions == [.screenLocked])
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await fired(runtime, "3-finger tap").isEmpty)
    runtime.handleSystemEvent(.sessionDidResignActive)
    runtime.handleSystemEvent(.screenUnlocked)
    #expect(runtime.suspensions == [.userSwitched])
    runtime.writeStatusNow()
    #expect(try RuntimeStatus.read(from: rig.statusURL).suspended == ["userSwitched"])
    runtime.handleSystemEvent(.sessionDidBecomeActive)
    #expect(runtime.suspensions.isEmpty)
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await fired(runtime, "3-finger tap", shift: 10) == ["Middle Click"])
    #expect(rig.log.contains("STATE   Suspended: the screen is locked"))
    #expect(rig.log.contains("STATE   Suspended: another user is active"))
    #expect(rig.log.contains("STATE   Resumed: another user is active no more"))
    runtime.stop()
}

@Test @MainActor func sleepAndWakeAreLogged() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    runtime.handleSystemEvent(.willSleep)
    #expect(runtime.suspensions == [.sleeping])
    runtime.handleSystemEvent(.didWake)
    #expect(runtime.suspensions.isEmpty)
    #expect(rig.log.contains("STATE   Suspended: the system is asleep"))
    #expect(rig.log.contains("STATE   Resumed: the system is asleep no more"))
    runtime.stop()
}

// MARK: - Tap to click (docs/09 §4)

@Test @MainActor func clickSuppressionFollowsTheTapToClickSetting() async throws {
    let rig = try Rig(config: profileRules)
    func clicking(_ on: Bool) -> [SystemGesture] {
        [
            SystemGesture(
                id: "Clicking", title: "Tap to click", enabled: on, fingers: 1, kind: .tap, suppressible: true,
                settingsPath: "System Settings ▸ Trackpad")
        ]
    }
    let off = rig.runtime(systemGestures: clicking(false))
    await off.start()
    #expect(!off.tapToClick)
    off.stop()
    let on = rig.runtime(systemGestures: clicking(true))
    await on.start()
    #expect(on.tapToClick)
    on.writeStatusNow()
    #expect(try RuntimeStatus.read(from: rig.statusURL).tapToClick == true)
    on.stop()
}

// MARK: - Watchdog gate (docs/03 §5)

@Suite("Watchdog gate")
struct WatchdogGateTests {
    let second: UInt64 = 1_000_000_000

    @Test func freshActivityIsNews() {
        #expect(WatchdogGate.isFresh(10 * second, lastChecked: 0, now: 11 * second))
    }

    @Test func noActivityOrAlreadyHandledIsNot() {
        #expect(!WatchdogGate.isFresh(0, lastChecked: 0, now: 11 * second))
        #expect(!WatchdogGate.isFresh(10 * second, lastChecked: 10 * second, now: 11 * second))
    }

    @Test func staleActivityIsNot() {
        #expect(!WatchdogGate.isFresh(10 * second, lastChecked: 0, now: 13 * second))
    }
}

// MARK: - Debug simulation follows the app (docs/13 §9)

@Test @MainActor func debugSimulationFiresNothingWhileThePauseLasts() async throws {
    let rig = try Rig(config: profileRules)
    let runtime = rig.runtime()
    await runtime.start()
    let tap = try frames("3-finger tap")
    let active = await runtime.runDebugSimulation(frames: tap, configURL: rig.configURL, traits: DeviceTraits())
    #expect(active.hasPrefix("finished: 1 event(s) (Middle Click)"))
    runtime.perform(.pause(minutes: 1))
    let paused = await runtime.runDebugSimulation(frames: tap, configURL: rig.configURL, traits: DeviceTraits())
    #expect(paused == "finished: 0 event(s)")
    runtime.perform(.resume)
    let safari = await runtime.runDebugSimulation(
        frames: try frames("4-finger tap"), configURL: rig.configURL, traits: DeviceTraits(),
        frontmost: "com.apple.Safari")
    #expect(safari == "finished: 1 event(s) (Safari Close Tab)")
    runtime.stop()
}
