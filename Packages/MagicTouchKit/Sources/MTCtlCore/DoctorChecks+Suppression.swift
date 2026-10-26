import ConfigModel
import ConfigStore
import MagicTouchRuntime
import SystemIntegration

/// The M4 doctor checks: built-in gesture conflicts and the app's event tap.
extension DoctorChecks {
    /// The built-in gestures that are on, and the `ConflictAnalyzer` findings (docs/04 §9).
    static func conflicts(_ loaded: LoadedConfig, systemGestures: [SystemGesture] = SystemGestureReader.read())
        -> [DoctorCheck]
    {
        let enabled = systemGestures.filter(\.enabled)
        let blocking = enabled.filter { !$0.suppressible }.map(\.title)
        var checks = [
            DoctorCheck(
                id: "systemGestures", status: .info, title: "Built-in gestures",
                detail: "\(enabled.count) on"
                    + (blocking.isEmpty ? "" : "; not suppressible: \(blocking.joined(separator: ", "))"))
        ]
        for conflict in ConflictAnalyzer.analyze(loaded.config, systemGestures: systemGestures)
        where conflict.severity != .info {
            let builtIn = conflict.kind == .duplicatesBuiltIn
            checks.append(
                DoctorCheck(
                    id: "conflict.\(conflict.kind.rawValue)", status: conflict.severity == .error ? .error : .warning,
                    title: builtIn ? "Built-in gesture conflict" : "Rule conflict",
                    detail: "\"\(conflict.ruleName)\": \(conflict.message)",
                    fix: conflict.systemGesture.map { "turn it off in \($0.settingsPath)" }
                        ?? "edit the rule in config.json (mtctl validate shows the path)"))
        }
        return checks
    }

    /// The app's event tap and its suppression counters (docs/09 §3), from the status file.
    /// Click gestures (docs/13 §12): their presses come from the app's event tap, so they need
    /// it running.
    static func clickGestures(_ config: MagicTouchConfig, status: RuntimeStatus?) -> [DoctorCheck] {
        let count = config.rules.filter { rule in
            guard rule.enabled else { return false }
            switch rule.trigger.gesture {
            case .click, .doubleClick, .longClick: return true
            default: return false
            }
        }.count
        guard count > 0 else { return [] }
        let rules = "\(count) click rule(s)"
        guard let status, status.isProcessAlive else {
            return [
                DoctorCheck(
                    id: "clickGestures", status: .info, title: "Click gestures",
                    detail: "\(rules); the app is not running")
            ]
        }
        let running = status.eventTap.state.hasPrefix("running")
        return [
            DoctorCheck(
                id: "clickGestures", status: running ? .ok : .warning, title: "Click gestures",
                detail: running
                    ? "\(rules); presses come from the event tap"
                    : "\(rules), but the event tap is not running — they can't fire",
                fix: "grant the app Accessibility, then relaunch it (docs/09 §1)")
        ]
    }

    static func eventTap(_ status: RuntimeStatus?) -> [DoctorCheck] {
        guard let status, status.isProcessAlive else {
            return [DoctorCheck(id: "eventTap", status: .info, title: "Event tap", detail: "the app is not running")]
        }
        let tap = status.eventTap
        let running = tap.state.hasPrefix("running")
        var detail = tap.state
        if let reenabled = tap.reenabled, reenabled > 0 { detail += ", re-enabled \(reenabled)×" }
        let counters = status.suppression
        var parts: [String] = []
        if let scroll = counters.scroll { parts.append("scroll \(scroll)") }
        if let momentum = counters.momentum { parts.append("momentum \(momentum)") }
        if let gestures = counters.gestures { parts.append("gestures \(gestures)") }
        if let clicks = counters.clicks { parts.append("clicks \(clicks)") }
        let breakdown = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        return [
            DoctorCheck(
                id: "eventTap", status: running ? .ok : .warning, title: "Event tap", detail: detail,
                fix: "grant the app Accessibility, then relaunch it (docs/09 §1)"),
            DoctorCheck(
                id: "suppression", status: .info, title: "Suppression",
                detail: "swallowed \(counters.swallowed)\(breakdown), leaked \(counters.leaked) "
                    + "(scroll events that reached an app before a claim)"),
        ]
    }
}
