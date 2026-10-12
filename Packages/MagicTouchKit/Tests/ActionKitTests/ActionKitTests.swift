import ConfigModel
import Foundation
import Testing

@testable import ActionKit

// MARK: - Fakes

@MainActor
final class FakeWorkspace: WorkspaceService {
    var opened: [String] = []
    var frontmost: String?

    func openApp(_ bundleID: String, toggle: Bool) async throws -> String {
        if toggle && frontmost == bundleID {
            opened.append("hide \(bundleID)")
            return "hid \(bundleID)"
        }
        opened.append("app \(bundleID)")
        return "launched \(bundleID)"
    }

    func open(_ url: URL) async throws { opened.append("url \(url.absoluteString)") }

    func openFile(_ path: String, withApp bundleID: String?) async throws {
        opened.append("file \(path) \(bundleID ?? "-")")
    }

    func frontmostBundleID() -> String? { frontmost }
    func appExists(_ bundleID: String) -> Bool { true }
}

final class FakeScripts: ScriptRunner {
    func runShell(_ command: String, shell: String, timeout: Duration, environment: [String: String]) async
        -> ScriptResult
    {
        if command == "fail" { return ScriptResult(exitCode: 3, output: "boom") }
        return ScriptResult(exitCode: 0, output: "\(shell) \(command) \(environment["MT_RULE_NAME"] ?? "")")
    }

    func runAppleScript(_ source: String) async -> ScriptResult { ScriptResult(exitCode: 0, output: source) }
    func runShortcut(_ name: String) async -> ScriptResult { ScriptResult(exitCode: 0, output: name) }
}

@MainActor
final class FakeWindows: WindowManager {
    var commands: [WindowCommand] = []

    func perform(_ command: WindowCommand) throws -> String {
        commands.append(command)
        return command.rawValue
    }
}

@MainActor
final class FakeSystem: SystemCommandService {
    var commands: [SystemCommand] = []

    func perform(_ command: SystemCommand) async throws -> String {
        commands.append(command)
        return "did \(command.name)"
    }
}

@MainActor
final class FakePermissions: PermissionReading {
    var isAccessibilityTrusted = true
    var isSecureInputEnabled = false
}

@MainActor
struct Rig {
    let poster = RecordingEventPoster()
    let workspace = FakeWorkspace()
    let windows = FakeWindows()
    let system = FakeSystem()
    let permissions = FakePermissions()
    let dispatcher: ActionDispatcher

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        dispatcher = ActionDispatcher(
            poster: poster, workspace: workspace, scripts: FakeScripts(), windows: windows, system: system,
            permissions: permissions, now: now)
    }
}

// MARK: - Synthetic events

@Test @MainActor func middleClickPostsOtherMouseButtonTwo() async {
    let rig = Rig()
    let report = await rig.dispatcher.run(.mouseClick(button: .middle, count: 1, modifiers: []))
    #expect(report.result == .ok)
    #expect(
        rig.poster.events == [
            .mouse(button: .middle, down: true, clickState: 1, modifiers: []),
            .mouse(button: .middle, down: false, clickState: 1, modifiers: []),
        ])
    #expect(
        rig.poster.events.map(\.description) == ["otherMouseDown button=2 click=1", "otherMouseUp button=2 click=1"])
}

@Test @MainActor func doubleClickWithModifiersSetsClickStateAndFlags() async {
    let rig = Rig()
    _ = await rig.dispatcher.run(.mouseClick(button: .left, count: 2, modifiers: [.cmd, .shift]))
    #expect(
        rig.poster.events == [
            .mouse(button: .left, down: true, clickState: 1, modifiers: [.shift, .cmd]),
            .mouse(button: .left, down: false, clickState: 1, modifiers: [.shift, .cmd]),
            .mouse(button: .left, down: true, clickState: 2, modifiers: [.shift, .cmd]),
            .mouse(button: .left, down: false, clickState: 2, modifiers: [.shift, .cmd]),
        ])
}

@Test func backAndForwardUseButtonsThreeAndFour() {
    #expect(SyntheticEvent.buttonNumber(.back) == 3)
    #expect(SyntheticEvent.buttonNumber(.forward) == 4)
    #expect(SyntheticEvent.buttonNumber(.right) == 1)
}

@Test @MainActor func keyShortcutPostsDownAndUpWithFlags() async {
    let rig = Rig()
    let report = await rig.dispatcher.run(.keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W"))
    #expect(report.result == .ok)
    #expect(rig.poster.events == SyntheticEvent.keyPress(13, modifiers: [.cmd]))
    #expect(report.details.contains("shortcut ⌘W"))
}

@Test @MainActor func systemKeyPostsNXEvents() async {
    let rig = Rig()
    _ = await rig.dispatcher.run(.systemKey(key: .volumeUp, fine: true))
    #expect(
        rig.poster.events == [
            .systemKey(.volumeUp, down: true, fine: true), .systemKey(.volumeUp, down: false, fine: true),
        ])
    #expect(SyntheticEvent.nxKeyType(.volumeUp) == 0)
    #expect(SyntheticEvent.nxKeyType(.mute) == 7)
    #expect(SyntheticEvent.nxKeyType(.keyboardBacklightDown) == 22)
}

@Test func eventFlagsMatchModifiers() {
    #expect(CGEventPoster.flags([.cmd, .shift]) == [.maskCommand, .maskShift])
    #expect(CGEventPoster.flags([.ctrl, .opt, .fn]) == [.maskControl, .maskAlternate, .maskSecondaryFn])
}

// MARK: - Adjust and stepped

@Test @MainActor func adjustStepsMapToStepActions() async {
    let rig = Rig()
    _ = await rig.dispatcher.run(
        .adjust(target: .volume, fine: false, invert: false), context: ActionContext(step: -2))
    #expect(
        rig.poster.events == SyntheticEvent.systemKeyPress(.volumeDown) + SyntheticEvent.systemKeyPress(.volumeDown))
    rig.poster.reset()
    _ = await rig.dispatcher.run(.adjust(target: .zoom, fine: false, invert: true), context: ActionContext(step: 1))
    #expect(rig.poster.events == SyntheticEvent.keyPress(27, modifiers: [.cmd]))
    rig.poster.reset()
    _ = await rig.dispatcher.run(
        .adjust(target: .scrollVertical, fine: false, invert: false), context: ActionContext(step: 2))
    #expect(rig.poster.events == [.scroll(vertical: 6, horizontal: 0)])
    _ = await rig.dispatcher.run(.adjust(target: .spaces, fine: false, invert: false))
    #expect(rig.system.commands == [.nextSpace])
}

@Test @MainActor func steppedRunsIncreaseOrDecrease() async {
    let rig = Rig()
    let action = Action.stepped(
        increase: .keyShortcut(keyCode: 1, modifiers: [], display: ""),
        decrease: .keyShortcut(keyCode: 2, modifiers: [], display: ""))
    _ = await rig.dispatcher.run(action, context: ActionContext(step: -1))
    #expect(rig.poster.events == SyntheticEvent.keyPress(2))
}

// MARK: - Other actions

@Test @MainActor func openActionsUseTheWorkspace() async throws {
    let rig = Rig()
    #expect(await rig.dispatcher.run(.openApp(bundleID: "com.apple.Terminal", toggle: false)).result == .ok)
    rig.workspace.frontmost = "com.apple.Terminal"
    _ = await rig.dispatcher.run(.openApp(bundleID: "com.apple.Terminal", toggle: true))
    let url = try #require(URL(string: "https://example.com"))
    _ = await rig.dispatcher.run(.openURL(url: url))
    _ = await rig.dispatcher.run(.openFile(path: "/tmp/x", withAppBundleID: nil))
    #expect(
        rig.workspace.opened == [
            "app com.apple.Terminal", "hide com.apple.Terminal", "url https://example.com", "file /tmp/x -",
        ])
}

@Test @MainActor func scriptsReportOutputAndFailures() async {
    let rig = Rig()
    let ok = await rig.dispatcher.run(
        .shell(command: "echo hi", shell: "/bin/zsh", timeoutSec: 5), context: ActionContext(ruleName: "R"))
    #expect(ok.result == .ok)
    #expect(ok.output == "/bin/zsh echo hi R")
    let failed = await rig.dispatcher.run(.shell(command: "fail", shell: "/bin/zsh", timeoutSec: 5))
    #expect(failed.result == .failed("/bin/zsh -lc exited with status 3"))
    #expect(await rig.dispatcher.run(.appleScript(source: "return 1")).result == .ok)
    #expect(await rig.dispatcher.run(.shortcut(name: "Foo")).result == .ok)
}

@Test @MainActor func windowAndSystemCommandsUseTheirServices() async {
    let rig = Rig()
    _ = await rig.dispatcher.run(.window(command: .leftHalf))
    _ = await rig.dispatcher.run(.system(command: .missionControl))
    #expect(rig.windows.commands == [.leftHalf])
    #expect(rig.system.commands == [.missionControl])
}

@Test @MainActor func sequenceRunsStepsInOrderAndStopsOnFailure() async {
    let rig = Rig()
    let report = await rig.dispatcher.run(
        .sequence(
            steps: [
                .keyShortcut(keyCode: 0, modifiers: [], display: ""),
                .shell(command: "fail", shell: "/bin/zsh", timeoutSec: 1),
                .keyShortcut(keyCode: 1, modifiers: [], display: ""),
            ], delayMs: 0))
    #expect(rig.poster.events == SyntheticEvent.keyPress(0))
    #expect(report.result != .ok)
    #expect(await rig.dispatcher.run(.none).result == .ok)
    #expect(await rig.dispatcher.run(.unsupported(raw: .object(["type": .string("x")]))).result != .ok)
}

// MARK: - Preconditions

@Test @MainActor func missingAccessibilitySkipsEventActions() async {
    let rig = Rig()
    rig.permissions.isAccessibilityTrusted = false
    #expect(
        await rig.dispatcher.run(.mouseClick(button: .left, count: 1, modifiers: [])).result
            == .skipped(.missingPermission(.accessibility)))
    #expect(
        await rig.dispatcher.run(.window(command: .maximize)).result == .skipped(.missingPermission(.accessibility)))
    #expect(await rig.dispatcher.run(.openApp(bundleID: "x", toggle: false)).result == .ok)
    #expect(rig.poster.events.isEmpty)
}

@Test @MainActor func secureInputSkipsKeysButNotClicks() async {
    let rig = Rig()
    rig.permissions.isSecureInputEnabled = true
    #expect(
        await rig.dispatcher.run(.keyShortcut(keyCode: 13, modifiers: [.cmd], display: "")).result
            == .skipped(.secureInput))
    #expect(await rig.dispatcher.run(.system(command: .nextSpace)).result == .skipped(.secureInput))
    #expect(await rig.dispatcher.run(.mouseClick(button: .middle, count: 1, modifiers: [])).result == .ok)
}

@Test @MainActor func cooldownAndDisabledRules() async {
    var time = ContinuousClock.now
    let rig = Rig(now: { time })
    var rule = Rule(
        name: "R", profileID: UUID(), trigger: Trigger(fingers: 3, gesture: .tap),
        action: .mouseClick(button: .middle, count: 1, modifiers: []), cooldownMs: 500)
    #expect(await rig.dispatcher.run(rule: rule).result == .ok)
    time += .milliseconds(100)
    #expect(await rig.dispatcher.run(rule: rule).result == .skipped(.cooldown))
    time += .milliseconds(600)
    #expect(await rig.dispatcher.run(rule: rule).result == .ok)
    rule.enabled = false
    #expect(await rig.dispatcher.run(rule: rule).result == .skipped(.disabled))
}

@Test @MainActor func keyBasedSystemCommandsUseTheDocumentedShortcuts() {
    #expect(LiveSystemCommands.keyShortcut(.nextSpace)?.keyCode == 124)
    #expect(LiveSystemCommands.keyShortcut(.nextSpace)?.modifiers == [.ctrl])
    #expect(LiveSystemCommands.keyShortcut(.previousSpace)?.keyCode == 123)
    #expect(LiveSystemCommands.keyShortcut(.switchToSpace(3))?.keyCode == 20)
    #expect(LiveSystemCommands.keyShortcut(.spotlight)?.modifiers == [.cmd])
    #expect(LiveSystemCommands.keyShortcut(.missionControl) == nil)
    #expect(SystemCommand.nextSpace.postsEvents && !SystemCommand.missionControl.postsEvents)
}

@Test func liveShellRunnerHonorsTimeoutAndEnvironment() async {
    let runner = LiveScriptRunner()
    let result = await runner.runShell(
        "echo $MT_GESTURE", shell: "/bin/sh", timeout: .seconds(5), environment: ["MT_GESTURE": "tap"])
    #expect(result.succeeded)
    #expect(result.output == "tap")
    let slow = await runner.runShell("sleep 5", shell: "/bin/sh", timeout: .milliseconds(200), environment: [:])
    #expect(slow.timedOut)
}
