import ConfigModel
import Foundation
import os

/// Runs actions (docs/05 §1): checks permissions, Secure Input and the cooldown, then executes
/// the action through the injected services.
@MainActor
public final class ActionDispatcher {
    private let poster: any EventPoster
    private let workspace: any WorkspaceService
    private let scripts: any ScriptRunner
    private let windows: any WindowManager
    private let system: any SystemCommandService
    private let permissions: any PermissionReading
    private let now: () -> ContinuousClock.Instant
    private var lastFired: [UUID: ContinuousClock.Instant] = [:]
    private let logger = Logger(subsystem: "com.magictouch.app", category: "actions")

    /// Creates a dispatcher.
    public init(
        poster: any EventPoster, workspace: any WorkspaceService, scripts: any ScriptRunner,
        windows: any WindowManager, system: any SystemCommandService, permissions: any PermissionReading,
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.poster = poster
        self.workspace = workspace
        self.scripts = scripts
        self.windows = windows
        self.system = system
        self.permissions = permissions
        self.now = now
    }

    /// Runs a rule's action, honoring `enabled` and the cooldown. Continuous steps
    /// (`context.step` set) skip the cooldown: a slide's steps are one gesture.
    public func run(rule: Rule, context: ActionContext? = nil) async -> ActionReport {
        guard rule.enabled else { return ActionReport(result: .skipped(.disabled)) }
        let time = now()
        if context?.step == nil {
            if rule.cooldownMs > 0, let last = lastFired[rule.id], time - last < .milliseconds(rule.cooldownMs) {
                return ActionReport(result: .skipped(.cooldown))
            }
            lastFired[rule.id] = time
        }
        let context =
            context
            ?? ActionContext(ruleName: rule.name, fingers: rule.trigger.fingers, gesture: rule.trigger.gesture.typeName)
        return await run(rule.action, context: context)
    }

    /// Runs one action.
    public func run(_ action: Action, context: ActionContext = ActionContext()) async -> ActionReport {
        let start = ContinuousClock.now
        var details: [String] = []
        var output: String?
        let result = await execute(action, context: context, depth: 0, details: &details, output: &output)
        let report = ActionReport(
            result: result, details: details, output: output, duration: ContinuousClock.now - start)
        let line = "\(action.typeName) → \(result.summary) \(details.joined(separator: "; "))"
        logger.info("\(line, privacy: .public)")
        return report
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func execute(
        _ action: Action, context: ActionContext, depth: Int, details: inout [String], output: inout String?
    ) async -> ActionResult {
        switch action {
        case .none:
            return .ok
        case .mouseClick(let button, let count, let modifiers):
            return post(
                SyntheticEvent.click(button, count: count, modifiers: modifiers), keys: false, details: &details)
        case .keyShortcut(let keyCode, let modifiers, let display):
            let result = post(SyntheticEvent.keyPress(keyCode, modifiers: modifiers), keys: true, details: &details)
            if result == .ok, !display.isEmpty { details.append("shortcut \(display)") }
            return result
        case .systemKey(let key, let fine):
            return post(SyntheticEvent.systemKeyPress(key, fine: fine), keys: false, details: &details)
        case .adjust(let target, let fine, let invert):
            let step = (context.step ?? 1) * (invert ? -1 : 1)
            if target == .scrollVertical || target == .scrollHorizontal {
                let lines = Int32(clamping: 3 * step)
                let event =
                    target == .scrollVertical
                    ? SyntheticEvent.scroll(vertical: lines, horizontal: 0)
                    : SyntheticEvent.scroll(vertical: 0, horizontal: lines)
                return post([event], keys: false, details: &details)
            }
            return await repeatStep(
                Self.stepAction(target, increase: step >= 0, fine: fine), times: abs(step), context: context,
                depth: depth, details: &details, output: &output)
        case .stepped(let increase, let decrease):
            let step = context.step ?? 1
            return await repeatStep(
                step >= 0 ? increase : decrease, times: abs(step), context: context, depth: depth, details: &details,
                output: &output)
        case .system(let command):
            if command.postsEvents {
                if let blocked = precondition(keys: true) { return blocked }
            }
            do {
                details.append(try await system.perform(command))
                return .ok
            } catch {
                return .failed(String(describing: error))
            }
        case .openApp(let bundleID, let toggle):
            do {
                details.append(try await workspace.openApp(bundleID, toggle: toggle))
                return .ok
            } catch {
                return .failed(String(describing: error))
            }
        case .openURL(let url):
            do {
                try await workspace.open(url)
                details.append("opened \(url.absoluteString)")
                return .ok
            } catch {
                return .failed(String(describing: error))
            }
        case .openFile(let path, let bundleID):
            do {
                try await workspace.openFile(path, withApp: bundleID)
                details.append("opened \(path)")
                return .ok
            } catch {
                return .failed(String(describing: error))
            }
        case .shortcut(let name):
            return script(
                await scripts.runShortcut(name), what: "shortcut \"\(name)\"", details: &details, output: &output)
        case .appleScript(let source):
            return script(await scripts.runAppleScript(source), what: "AppleScript", details: &details, output: &output)
        case .shell(let command, let shell, let timeoutSec):
            let result = await scripts.runShell(
                command, shell: shell, timeout: .seconds(timeoutSec), environment: context.environment)
            return script(result, what: "\(shell) -lc", details: &details, output: &output)
        case .window(let command):
            if let blocked = precondition(keys: false) { return blocked }
            do {
                details.append(try windows.perform(command))
                return .ok
            } catch {
                return .failed(String(describing: error))
            }
        case .sequence(let steps, let delayMs):
            guard depth < 3 else { return .failed("sequence nested too deeply") }
            for (index, step) in steps.prefix(20).enumerated() {
                if index > 0 && delayMs > 0 { try? await Task.sleep(for: .milliseconds(delayMs)) }
                let result = await execute(step, context: context, depth: depth + 1, details: &details, output: &output)
                guard result == .ok else { return result }
            }
            return .ok
        case .unsupported(let raw):
            return .failed("unsupported action type \"\(raw.typeName ?? "?")\" (requires a newer version)")
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func repeatStep(
        _ action: Action, times: Int, context: ActionContext, depth: Int, details: inout [String],
        output: inout String?
    ) async -> ActionResult {
        guard depth < 3 else { return .failed("stepped actions nested too deeply") }
        var stepContext = context
        stepContext.step = nil
        for _ in 0..<min(times, 50) {
            let result = await execute(
                action, context: stepContext, depth: depth + 1, details: &details, output: &output)
            guard result == .ok else { return result }
        }
        return .ok
    }

    /// The precondition result, or `nil` when the action may run.
    private func precondition(keys: Bool) -> ActionResult? {
        guard permissions.isAccessibilityTrusted else { return .skipped(.missingPermission(.accessibility)) }
        if keys && permissions.isSecureInputEnabled { return .skipped(.secureInput) }
        return nil
    }

    private func post(_ events: [SyntheticEvent], keys: Bool, details: inout [String]) -> ActionResult {
        if let blocked = precondition(keys: keys) { return blocked }
        do {
            try poster.post(events)
            details.append("posted " + events.map(\.description).joined(separator: ", "))
            return .ok
        } catch {
            return .failed(String(describing: error))
        }
    }

    private func script(_ result: ScriptResult, what: String, details: inout [String], output: inout String?)
        -> ActionResult
    {
        if !result.output.isEmpty { output = result.output }
        if result.timedOut { return .failed("\(what) timed out") }
        if let message = result.errorMessage { return .failed("\(what): \(message)") }
        guard result.exitCode == 0 else { return .failed("\(what) exited with status \(result.exitCode)") }
        details.append("ran \(what)")
        return .ok
    }

    /// The step action of an `adjust` target (docs/05 §2.4). Scrolling has no action form; the
    /// dispatcher posts scroll events for it directly.
    public static func stepAction(_ target: AdjustTarget, increase: Bool, fine: Bool) -> Action {
        switch target {
        case .volume: .systemKey(key: increase ? .volumeUp : .volumeDown, fine: fine)
        case .brightness: .systemKey(key: increase ? .brightnessUp : .brightnessDown, fine: fine)
        case .keyboardBacklight: .systemKey(key: increase ? .keyboardBacklightUp : .keyboardBacklightDown, fine: fine)
        case .scrollVertical, .scrollHorizontal: .unsupported(raw: .object(["type": .string("scroll")]))
        case .zoom: .keyShortcut(keyCode: increase ? 24 : 27, modifiers: [.cmd], display: increase ? "⌘=" : "⌘-")
        case .tabs:
            .keyShortcut(
                keyCode: 48, modifiers: increase ? [.ctrl] : [.ctrl, .shift], display: increase ? "⌃⇥" : "⌃⇧⇥")
        case .spaces: .system(command: increase ? .nextSpace : .previousSpace)
        }
    }
}

extension SystemCommand {
    /// Whether the command is carried out by posting key events (so it needs Accessibility and
    /// is blocked by Secure Input). Dock notifications, app launches and `pmset` are not.
    public var postsEvents: Bool {
        switch self {
        case .nextSpace, .previousSpace, .switchToSpace, .spotlight, .lockScreen, .screenshot, .forceQuitDialog,
            .notificationCenter, .dictation:
            true
        case .missionControl, .appExpose, .showDesktop, .launchpad, .sleepDisplay, .siri, .unsupported:
            false
        }
    }
}
