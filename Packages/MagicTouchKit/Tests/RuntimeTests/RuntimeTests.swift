import ActionKit
import ConfigModel
import Foundation
import GestureEngine
import Testing
import TouchCore
import TouchScript

@testable import MagicTouchRuntime

// MARK: - Fakes

@MainActor
private final class NoWorkspace: WorkspaceService {
    var opened: [String] = []
    func openApp(_ bundleID: String, toggle: Bool) async throws -> String {
        opened.append(bundleID)
        return "launched \(bundleID)"
    }
    func open(_ url: URL) async throws {}
    func openFile(_ path: String, withApp bundleID: String?) async throws {}
    func frontmostBundleID() -> String? { nil }
    func appExists(_ bundleID: String) -> Bool { true }
}

private final class NoScripts: ScriptRunner {
    func runShell(_ command: String, shell: String, timeout: Duration, environment: [String: String]) async
        -> ScriptResult
    {
        try? await Task.sleep(for: .milliseconds(50))
        return ScriptResult(exitCode: 0, output: environment["MT_RULE_NAME"] ?? "")
    }
    func runAppleScript(_ source: String) async -> ScriptResult { ScriptResult(exitCode: 0) }
    func runShortcut(_ name: String) async -> ScriptResult { ScriptResult(exitCode: 0) }
}

@MainActor
private final class NoWindows: WindowManager {
    func perform(_ command: WindowCommand) throws -> String { command.rawValue }
}

@MainActor
private final class NoSystem: SystemCommandService {
    var commands: [SystemCommand] = []
    func perform(_ command: SystemCommand) async throws -> String {
        commands.append(command)
        return command.name
    }
}

@MainActor
private final class Trusted: PermissionReading {
    var isAccessibilityTrusted = true
    var isSecureInputEnabled = false
}

@MainActor
private final class Fixture {
    let folder: URL
    let configURL: URL
    let logURL: URL
    let statusURL: URL
    let poster = RecordingEventPoster()
    let workspace = NoWorkspace()
    let system = NoSystem()

    init(config: String) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "mt-runtime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        configURL = folder.appending(path: "config.json")
        logURL = folder.appending(path: "magictouch.log")
        statusURL = folder.appending(path: "status.json")
        try Data(config.utf8).write(to: configURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func runtime(execute: Bool, source: MagicTouchRuntime.Source = .manual, watch: Bool = false) -> MagicTouchRuntime {
        let services = MagicTouchRuntime.Services(
            poster: poster, workspace: workspace, scripts: NoScripts(), windows: NoWindows(), system: system,
            permissions: Trusted())
        var options = MagicTouchRuntime.Options(
            configURL: configURL, source: source, execute: execute, logFileURL: logURL, statusFileURL: statusURL,
            watchConfig: watch)
        options.systemGestures = { [] }
        return MagicTouchRuntime(options: options, services: services)
    }

    var log: String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }
}

private let e2eRules = """
    {"schemaVersion": 1, "rules": [
      {"name": "Middle Click", "trigger": {"fingers": 3, "gesture": {"type": "tap"}},
       "action": {"type": "mouseClick", "button": "middle"}},
      {"name": "Mission Control", "trigger": {"fingers": 4, "gesture": {"type": "swipe", "direction": "up"}},
       "action": {"type": "system", "command": "missionControl"}},
      {"name": "Launch Terminal", "trigger": {"fingers": 2, "zone": "Left Edge",
       "gesture": {"type": "swipe", "direction": "up"}},
       "action": {"type": "openApp", "bundleID": "com.apple.Terminal"}},
      {"name": "Marker", "trigger": {"fingers": 1, "zone": "Top-Left Corner", "gesture": {"type": "longPress"}},
       "action": {"type": "shell", "command": "true"}}
    ]}
    """

private func frames(_ phrase: String, at start: (Double, Double) = (0.5, 0.5)) throws -> [TouchFrame] {
    try GesturePhrase(parsing: phrase).script(start: start).frames()
}

// MARK: - Tests

@Test @MainActor func simulatedTapPostsAMiddleClickAndLogsIt() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true)
    var records: [TriggerRecord] = []
    await runtime.start()
    runtime.onEvent = { if case .triggered(let record) = $0 { records.append(record) } }
    await runtime.play(try frames("3-finger tap"))
    #expect(
        fixture.poster.events.map(\.description) == [
            "otherMouseDown button=2 click=1", "otherMouseUp button=2 click=1",
        ])
    #expect(records.map(\.ruleName) == ["Middle Click"])
    #expect(records.first?.ok == true && records.first?.dryRun == false)
    #expect(fixture.log.contains("FIRED   \"Middle Click\" (3·tap, Whole Pad) → mouseClick(middle) ok"))
    #expect(fixture.log.contains("CONFIG  Loaded config.json: 4 rules (4 enabled)"))
    runtime.stop()
}

@Test @MainActor func swipesRunSystemCommandsAndZonesOpenApps() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true)
    await runtime.start()
    await runtime.play(try frames("4-finger swipe up"))
    await runtime.play(try frames("2-finger swipe up", at: (0.1, 0.4)).map { shifted($0, by: 10) })
    await runtime.play(try frames("2-finger swipe up", at: (0.5, 0.4)).map { shifted($0, by: 20) })
    #expect(fixture.system.commands == [.missionControl])
    #expect(fixture.workspace.opened == ["com.apple.Terminal"])
    runtime.stop()
}

@Test @MainActor func scriptActionsRunWithoutBlockingAndAreAwaited() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true)
    var records: [TriggerRecord] = []
    await runtime.start()
    runtime.onEvent = { if case .triggered(let record) = $0 { records.append(record) } }
    await runtime.play(try frames("1-finger long-press", at: (0.1, 0.9)))
    #expect(records.map(\.ruleName) == ["Marker"])
    #expect(records.first?.output == "Marker")
    runtime.stop()
}

@Test @MainActor func dryRunRecognizesWithoutActions() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: false)
    var records: [TriggerRecord] = []
    await runtime.start()
    runtime.onEvent = { if case .triggered(let record) = $0 { records.append(record) } }
    await runtime.play(try frames("3-finger tap"))
    #expect(fixture.poster.events.isEmpty)
    #expect(records.first?.dryRun == true)
    #expect(records.first?.result == "skipped (dry run)")
    #expect(fixture.log.contains("(dry run)"))
}

@Test @MainActor func menuDryRunAndDisableStopActions() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true)
    await runtime.start()
    runtime.setDryRun(true)
    await runtime.play(try frames("3-finger tap"))
    #expect(fixture.poster.events.isEmpty)
    runtime.setDryRun(false)
    runtime.setEnabled(false)
    try? await Task.sleep(for: .milliseconds(50))
    await runtime.play(try frames("3-finger tap").map { shifted($0, by: 10) })
    #expect(fixture.poster.events.isEmpty)
    runtime.setEnabled(true)
    try? await Task.sleep(for: .milliseconds(50))
    await runtime.play(try frames("3-finger tap").map { shifted($0, by: 20) })
    #expect(fixture.poster.events.count == 2)
}

@Test @MainActor func configEditsReloadAndInvalidEditsKeepTheLastRules() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true, watch: true)
    await runtime.start()
    #expect(runtime.ruleSet.rules.count == 4)

    let oneRule = """
        {"schemaVersion": 1, "rules": [{"name": "Only", "trigger": {"fingers": 3, "gesture": {"type": "tap"}},
         "action": {"type": "none"}}]}
        """
    try Data(oneRule.utf8).write(to: fixture.configURL)
    for _ in 0..<100 where runtime.ruleSet.rules.count != 1 { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(runtime.ruleSet.rules.map(\.name) == ["Only"])
    #expect(fixture.log.contains("CONFIG  Reloaded config.json: 1 rules"))

    try Data("{ nope".utf8).write(to: fixture.configURL)
    for _ in 0..<100 where !runtime.issues.contains(where: { $0.id == "config.file" }) {
        try? await Task.sleep(for: .milliseconds(20))
    }
    #expect(runtime.ruleSet.rules.map(\.name) == ["Only"])
    #expect(runtime.issues.contains { $0.id == "config.file" })
    #expect(fixture.log.contains("ISSUE   Config file invalid — keeping the last valid rules"))
    runtime.stop()
}

@Test @MainActor func statusFileReflectsTheRuntime() async throws {
    let fixture = try Fixture(config: e2eRules)
    let runtime = fixture.runtime(execute: true)
    await runtime.start()
    await runtime.play(try frames("3-finger tap"))
    runtime.stop()
    let status = try RuntimeStatus.read(from: fixture.statusURL)
    #expect(status.enabled && !status.paused)
    #expect(status.config.rules == 4 && status.config.active == 4)
    #expect(status.recentTriggers.first?.ruleName == "Middle Click")
    #expect(status.isProcessAlive)
}

@Test @MainActor func activityLogRotates() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mt-log-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = ActivityLog(fileURL: folder.appending(path: "magictouch.log"))
    let line = String(repeating: "x", count: 1024 * 1024)
    for _ in 0..<12 { log.write("INFO", line) }
    #expect(log.rotatedFiles.count == 2)
    #expect(log.raise(Issue(id: "a", severity: .warning, message: "m")))
    #expect(!log.raise(Issue(id: "a", severity: .warning, message: "m")))
    #expect(log.clear("a"))
}

@Test func descriptionsReadWell() {
    #expect(Action.mouseClick(button: .middle, count: 1, modifiers: []).summary == "mouseClick(middle)")
    #expect(Action.keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W").summary == "keyShortcut(⌘W)")
    #expect(Action.system(command: .switchToSpace(2)).summary == "system(switchToSpace)")
    #expect(Gesture.swipe(direction: .up).shortName == "swipe ↑")
    #expect(Action.shell(command: "true", shell: "/bin/zsh", timeoutSec: 1).isLongRunning)
}

/// Moves a frame later in time, so consecutive simulations do not overlap.
private func shifted(_ frame: TouchFrame, by seconds: Double) -> TouchFrame {
    var copy = frame
    copy.timestamp += seconds
    return copy
}
