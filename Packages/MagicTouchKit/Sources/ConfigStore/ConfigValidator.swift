import ConfigModel
import Foundation

/// Semantic checks of one rule (docs/06 §3). Rules with errors are skipped by the engine but
/// stay in the file; warnings are reported only.
public enum ConfigValidator {
    /// The deepest a sequence may nest.
    public static let maxSequenceDepth = 3
    /// The most steps a sequence may hold.
    public static let maxSequenceSteps = 20

    // swiftlint:disable cyclomatic_complexity
    /// The issues of `rule`.
    public static func validate(
        rule: Rule, path: String, zones: [Zone], environment: ValidationEnvironment = ValidationEnvironment()
    ) -> [ConfigIssue] {
        var issues: [ConfigIssue] = []
        func error(_ field: String?, _ message: String) {
            issues.append(.error(path, rule: rule.name, field: field, message))
        }
        func warning(_ field: String?, _ message: String) {
            issues.append(.warning(path, rule: rule.name, field: field, message))
        }

        let trigger = rule.trigger
        if !(1...5).contains(trigger.fingers) { error("trigger.fingers", "must be 1–5, not \(trigger.fingers)") }
        if let zoneID = trigger.zoneID, !zones.contains(where: { $0.id == zoneID }) {
            error("trigger.zoneID", "zone \(zoneID.uuidString) does not exist")
        }
        if !(-10...10).contains(rule.priority) { warning("priority", "should be -10…10; it is clamped") }
        if rule.cooldownMs < 0 { error("cooldownMs", "must not be negative") }

        switch trigger.gesture {
        case .unsupported(let raw):
            error("trigger.gesture.type", "unknown gesture type \"\(raw.typeName ?? "?")\"")
        case .pinch, .rotate, .tipTap:
            if trigger.fingers < 2 { error("trigger.fingers", "\(trigger.gesture.typeName) needs at least 2 fingers") }
        case .longPress(let interval), .longClick(let interval):
            if let interval, interval < 50 { error("trigger.gesture.repeatIntervalMs", "must be at least 50 ms") }
        default:
            break
        }

        if isContinuous(trigger.gesture) {
            switch rule.action {
            case .adjust, .stepped, .systemKey, .none: break
            default:
                warning("action", "\(rule.action.typeName) runs on every step of a continuous gesture")
            }
        }
        validate(
            action: rule.action, field: "action", depth: 0, environment: environment, error: error, warning: warning)
        return issues
    }
    // swiftlint:enable cyclomatic_complexity

    /// Whether a gesture reports continuous steps.
    public static func isContinuous(_ gesture: Gesture) -> Bool {
        switch gesture {
        case .slide: true
        case .pinch(_, let continuous), .rotate(_, let continuous): continuous
        default: false
        }
    }

    // swiftlint:disable:next function_parameter_count cyclomatic_complexity
    private static func validate(
        action: Action, field: String, depth: Int, environment: ValidationEnvironment,
        error: (String?, String) -> Void, warning: (String?, String) -> Void
    ) {
        switch action {
        case .unsupported(let raw):
            error("\(field).type", "unknown action type \"\(raw.typeName ?? "?")\"")
        case .mouseClick(_, let count, _):
            if !(1...3).contains(count) { error("\(field).count", "must be 1–3") }
        case .keyShortcut(let keyCode, _, _):
            if keyCode > 127 { error("\(field).keyCode", "must be a virtual key code 0–127") }
        case .system(let command):
            switch command {
            case .unsupported: error("\(field).command", "unknown system command \"\(command.name)\"")
            case .switchToSpace(let space) where !(1...9).contains(space):
                error("\(field).command.space", "must be 1–9")
            default: break
            }
        case .openApp(let bundleID, _):
            if bundleID.isEmpty {
                error("\(field).bundleID", "is empty")
            } else if let appExists = environment.appExists, !appExists(bundleID) {
                warning("\(field).bundleID", "no app with bundle ID \"\(bundleID)\" is installed")
            }
        case .openFile(let path, _):
            if path.isEmpty { error("\(field).path", "is empty") }
        case .shortcut(let name):
            if name.isEmpty { error("\(field).name", "is empty") }
        case .appleScript(let source):
            if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error("\(field).source", "is empty") }
        case .shell(let command, let shell, let timeout):
            if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error("\(field).command", "is empty") }
            if !shell.hasPrefix("/") { error("\(field).shell", "must be an absolute path such as /bin/zsh") }
            if timeout <= 0 { error("\(field).timeoutSec", "must be positive") }
        case .sequence(let steps, let delayMs):
            if depth + 1 > maxSequenceDepth { error(field, "sequences nest at most \(maxSequenceDepth) deep") }
            if steps.count > maxSequenceSteps { error("\(field).steps", "at most \(maxSequenceSteps) steps") }
            if delayMs < 0 { error("\(field).delayMs", "must not be negative") }
            for (index, step) in steps.enumerated() {
                validate(
                    action: step, field: "\(field).steps[\(index)]", depth: depth + 1, environment: environment,
                    error: error, warning: warning)
            }
        case .stepped(let increase, let decrease):
            validate(
                action: increase, field: "\(field).increase", depth: depth + 1, environment: environment, error: error,
                warning: warning)
            validate(
                action: decrease, field: "\(field).decrease", depth: depth + 1, environment: environment, error: error,
                warning: warning)
        case .none, .systemKey, .adjust, .openURL, .window:
            break
        }
    }
}

/// Upgrades older config files before decoding (docs/06 §4).
///
/// Each step turns a version-`from` tree into a version-`from + 1` tree. Version 1 is the first
/// published format, so there are no steps yet; this is the scaffold later versions extend.
public enum ConfigMigrator {
    /// One migration step.
    public typealias Step = (from: Int, migrate: @Sendable (inout [String: JSONValue]) throws -> Void)

    /// The ordered steps.
    public static let steps: [Step] = []

    /// A migration failure.
    public struct MigrationError: Error, CustomStringConvertible {
        /// What went wrong.
        public let description: String
    }

    /// Runs the steps from `version` up to the current version and sets `schemaVersion`.
    public static func migrate(
        _ root: inout [String: JSONValue], from version: Int, steps: [Step] = ConfigMigrator.steps,
        target: Int = MagicTouchConfig.currentSchemaVersion
    ) throws {
        var current = version
        while current < target {
            guard let step = steps.first(where: { $0.from == current }) else {
                throw MigrationError(description: "no migration from schemaVersion \(current)")
            }
            try step.migrate(&root)
            current += 1
        }
        root["schemaVersion"] = .number(Double(target))
    }
}
