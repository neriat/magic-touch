import ActionKit
import ApplicationServices
import ConfigModel
import ConfigStore
import Foundation
import MagicTouchRuntime

/// `mtctl run-action '<json>'` and `mtctl run-action --rule NAME` (docs/13 §2): runs one action
/// through the real `ActionDispatcher` and prints the result.
enum RunActionCommand {
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["json"], options: ["rule", "config", "delay"], maxPositionals: 1)
        let (action, name) = try resolveAction(parsed)
        if let delay = parsed.value("delay") {
            let seconds = try ParsedArguments.duration(delay)
            if !parsed.has("json") { print("waiting \(delay)…") }
            try? await Task.sleep(for: .seconds(seconds))
        }
        if requiresAccessibility(action) && !AXIsProcessTrusted() {
            throw CommandFailure(
                "\(TerminalApp.accessibilityHint()) — \(action.summary) needs it to post events",
                code: .missingPermission)
        }
        let services = MagicTouchRuntime.Services.live(commandLine: true)
        let dispatcher = ActionDispatcher(
            poster: services.poster, workspace: services.workspace, scripts: services.scripts,
            windows: services.windows, system: services.system, permissions: services.permissions)
        let context = ActionContext(ruleName: name ?? "mtctl run-action", fingers: 0, gesture: "run-action")
        let report = await dispatcher.run(action, context: context)
        let milliseconds =
            Double(report.duration.components.seconds) * 1000
            + Double(report.duration.components.attoseconds) / 1e15
        if parsed.has("json") {
            var object: [String: Any] = [
                "action": action.summary, "type": action.typeName, "result": report.result.summary,
                "ok": report.result.isOK, "details": report.details, "durationMs": (milliseconds * 10).rounded() / 10,
            ]
            if let name { object["rule"] = name }
            if let output = report.output { object["output"] = output }
            Console.json(object)
        } else {
            let detail = report.details.isEmpty ? "" : " — " + report.details.joined(separator: "; ")
            print("→ \(action.summary): \(report.result.summary)\(detail) (\(String(format: "%.1f", milliseconds)) ms)")
            if let output = report.output { print("  output: \(output)") }
        }
        switch report.result {
        case .ok: return .success
        case .skipped(.missingPermission): return .missingPermission
        case .skipped, .failed: return .commandError
        }
    }

    /// The action from the JSON argument or the named rule.
    static func resolveAction(_ parsed: ParsedArguments) throws(CommandFailure) -> (Action, String?) {
        if let ruleName = parsed.value("rule") {
            guard parsed.positionals.isEmpty else { throw CommandFailure("pass either an action JSON or --rule") }
            let url = configURL(parsed.value("config"))
            let check = try ConfigCheck.run(url: url)
            if let fatal = check.fatal {
                throw CommandFailure("\(url.path): \(fatal.description)", code: .configInvalid)
            }
            guard let rule = check.loaded?.config.rules.first(where: { $0.name.lowercased() == ruleName.lowercased() })
            else {
                throw CommandFailure("no valid rule named \"\(ruleName)\" in \(url.path)")
            }
            return (rule.action, rule.name)
        }
        guard let json = parsed.positionals.first else {
            throw CommandFailure("pass an action as JSON, such as '{\"type\":\"mouseClick\",\"button\":\"middle\"}'")
        }
        return (try parseAction(json), nil)
    }

    /// Parses an action written like in config.json (so `"keys": "cmd+w"` and defaults work).
    static func parseAction(_ json: String) throws(CommandFailure) -> Action {
        let actionValue: JSONValue
        do {
            actionValue = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        } catch {
            throw CommandFailure("the action is not valid JSON: \(error.localizedDescription)")
        }
        let wrapper = JSONValue.object([
            "schemaVersion": .number(1),
            "rules": .array([
                .object([
                    "name": .string("run-action"),
                    "trigger": .object(["fingers": .number(1), "gesture": .string("tap")]),
                    "action": actionValue,
                ])
            ]),
        ])
        let loaded: LoadedConfig
        do {
            loaded = try ConfigLoader.load(json: wrapper)
        } catch {
            throw CommandFailure(error.description)
        }
        guard let rule = loaded.config.rules.first else {
            let message = loaded.errors.map { ($0.field.map { "\($0) — " } ?? "") + $0.message }.joined(separator: "; ")
            throw CommandFailure("invalid action: \(message.replacingOccurrences(of: "action.", with: ""))")
        }
        return rule.action
    }

    /// Whether running `action` posts events or uses the Accessibility API.
    static func requiresAccessibility(_ action: Action) -> Bool {
        switch action {
        case .mouseClick, .keyShortcut, .systemKey, .adjust, .window: true
        case .system(let command): command.postsEvents
        case .sequence(let steps, _): steps.contains(where: requiresAccessibility)
        case .stepped(let increase, let decrease): requiresAccessibility(increase) || requiresAccessibility(decrease)
        default: false
        }
    }
}
