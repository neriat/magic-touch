import Foundation

/// One problem found in a config file (docs/06 §3, docs/13 §2).
public struct ConfigIssue: Sendable, Hashable, CustomStringConvertible {
    /// How bad it is.
    public enum Severity: String, Sendable, Hashable, Codable {
        /// The rule (or the whole file) cannot run.
        case error
        /// The config runs, but something looks wrong.
        case warning
        /// Worth knowing, nothing to fix (for example a tap that waits for a double-tap).
        case info
    }

    /// How bad it is.
    public var severity: Severity
    /// The JSON path of the object with the problem, such as `rules[3]`.
    public var path: String
    /// The rule's name, when the issue belongs to a rule.
    public var ruleName: String?
    /// The field inside the object, such as `action.bundleID`.
    public var field: String?
    /// What is wrong.
    public var message: String

    /// Creates an issue.
    public init(severity: Severity, path: String, ruleName: String? = nil, field: String? = nil, message: String) {
        self.severity = severity
        self.path = path
        self.ruleName = ruleName
        self.field = field
        self.message = message
    }

    /// An error.
    public static func error(_ path: String, rule: String? = nil, field: String? = nil, _ message: String)
        -> ConfigIssue
    {
        ConfigIssue(severity: .error, path: path, ruleName: rule, field: field, message: message)
    }

    /// An informational note.
    public static func info(_ path: String, rule: String? = nil, field: String? = nil, _ message: String)
        -> ConfigIssue
    {
        ConfigIssue(severity: .info, path: path, ruleName: rule, field: field, message: message)
    }

    /// A warning.
    public static func warning(_ path: String, rule: String? = nil, field: String? = nil, _ message: String)
        -> ConfigIssue
    {
        ConfigIssue(severity: .warning, path: path, ruleName: rule, field: field, message: message)
    }

    /// The line `mtctl validate` prints, such as
    /// `✘ rules[3] "Launch Foo": action.bundleID — no app with this bundle ID is installed`.
    public var description: String {
        var line =
            switch severity {
            case .error: "✘ "
            case .warning: "⚠ "
            case .info: "ℹ "
            }
        line += path.isEmpty ? "config" : path
        if let ruleName { line += " \"\(ruleName)\"" }
        line += ": "
        if let field { line += "\(field) — " }
        line += message
        return line
    }
}

/// Why a config file could not be used at all.
public enum ConfigLoadError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The file could not be read.
    case unreadable(path: String, reason: String)
    /// The file is not valid JSON.
    case syntax(String)
    /// The top level is not an object, or a section has the wrong shape.
    case structure(String)
    /// `schemaVersion` is newer than this build understands.
    case newerSchema(found: Int, supported: Int)

    /// A message for the log, the menu and `mtctl validate`.
    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "cannot read \(path): \(reason)"
        case .syntax(let message): "not valid JSON: \(message)"
        case .structure(let message): message
        case .newerSchema(let found, let supported):
            "created by a newer Magic Touch (schemaVersion \(found); this build reads up to \(supported))"
        }
    }
}
