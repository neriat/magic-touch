import ConfigModel
import Foundation

/// A permission an action may need (docs/05 §4).
public enum Permission: String, Sendable, Hashable, Codable {
    /// Accessibility: posting events and window management.
    case accessibility
    /// Automation of another app (AppleScript).
    case automation
}

/// Why an action did not run.
public enum SkipReason: Sendable, Hashable, CustomStringConvertible {
    /// Dry run: recognized and logged only.
    case dryRun
    /// Secure Input is on (a password field has focus), so keys cannot be posted.
    case secureInput
    /// A permission is missing.
    case missingPermission(Permission)
    /// The rule is turned off.
    case disabled
    /// The rule fired again within its cooldown.
    case cooldown

    /// A short description for the log.
    public var description: String {
        switch self {
        case .dryRun: "dry run"
        case .secureInput: "Secure Input is on"
        case .missingPermission(let permission): "\(permission.rawValue) permission missing"
        case .disabled: "disabled"
        case .cooldown: "cooldown"
        }
    }
}

/// The outcome of an action (docs/05 §1).
public enum ActionResult: Sendable, Hashable {
    /// It ran.
    case ok
    /// It did not run.
    case skipped(SkipReason)
    /// It ran and failed.
    case failed(String)

    /// "ok", "skipped (dry run)" or "failed: …".
    public var summary: String {
        switch self {
        case .ok: "ok"
        case .skipped(let reason): "skipped (\(reason))"
        case .failed(let message): "failed: \(message)"
        }
    }

    /// Whether the action ran successfully.
    public var isOK: Bool { self == .ok }
}

/// What running an action did, with details for the log and `mtctl`.
public struct ActionReport: Sendable, Hashable {
    /// The outcome.
    public var result: ActionResult
    /// How it was done, such as "Dock notification com.apple.expose.awake" or "posted ⌘W".
    public var details: [String]
    /// The script output, truncated to 4 KB.
    public var output: String?
    /// How long it took.
    public var duration: Duration

    /// Creates a report.
    public init(result: ActionResult, details: [String] = [], output: String? = nil, duration: Duration = .zero) {
        self.result = result
        self.details = details
        self.output = output
        self.duration = duration
    }
}

/// Facts about the gesture that triggered an action. Scripts see them as environment
/// variables (`MT_RULE_NAME`, `MT_FINGERS`, `MT_GESTURE`, `MT_STEP`).
public struct ActionContext: Sendable, Hashable {
    /// The rule's name.
    public var ruleName: String
    /// The trigger's finger count.
    public var fingers: Int
    /// The gesture type, such as `tap`.
    public var gesture: String
    /// The step of a continuous gesture (signed), if any.
    public var step: Int?

    /// Creates a context.
    public init(ruleName: String = "", fingers: Int = 0, gesture: String = "", step: Int? = nil) {
        self.ruleName = ruleName
        self.fingers = fingers
        self.gesture = gesture
        self.step = step
    }

    /// The environment variables for scripts.
    public var environment: [String: String] {
        var values = ["MT_RULE_NAME": ruleName, "MT_FINGERS": String(fingers), "MT_GESTURE": gesture]
        if let step { values["MT_STEP"] = String(step) }
        return values
    }
}

/// The result of a script.
public struct ScriptResult: Sendable, Hashable {
    /// The exit status (0 is success). AppleScript errors use their error number.
    public var exitCode: Int32
    /// Standard output and error, truncated to 4 KB.
    public var output: String
    /// An error message, if it failed.
    public var errorMessage: String?
    /// Whether the timeout killed it.
    public var timedOut: Bool

    /// Creates a result.
    public init(exitCode: Int32, output: String = "", errorMessage: String? = nil, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.output = output
        self.errorMessage = errorMessage
        self.timedOut = timedOut
    }

    /// Whether it succeeded.
    public var succeeded: Bool { exitCode == 0 && !timedOut && errorMessage == nil }
}

/// Opens apps, URLs and files.
@MainActor
public protocol WorkspaceService {
    /// Launches the app, or hides it when `toggle` is set and it is frontmost. Returns what it did.
    func openApp(_ bundleID: String, toggle: Bool) async throws -> String
    /// Opens a URL.
    func open(_ url: URL) async throws
    /// Opens a file or folder, optionally with a given app.
    func openFile(_ path: String, withApp bundleID: String?) async throws
    /// The frontmost app's bundle ID.
    func frontmostBundleID() -> String?
    /// Whether an app with this bundle ID is installed.
    func appExists(_ bundleID: String) -> Bool
}

/// Runs shell commands, AppleScript and Shortcuts, off the main actor.
public protocol ScriptRunner: Sendable {
    /// Runs `command` with `shell -lc`, killing it after `timeout`.
    func runShell(_ command: String, shell: String, timeout: Duration, environment: [String: String]) async
        -> ScriptResult
    /// Runs AppleScript source (compiled once and cached).
    func runAppleScript(_ source: String) async -> ScriptResult
    /// Runs a Shortcuts shortcut by name.
    func runShortcut(_ name: String) async -> ScriptResult
}

/// Moves and resizes the focused window.
@MainActor
public protocol WindowManager {
    /// Performs `command` on the frontmost app's focused window. Returns what it did.
    func perform(_ command: WindowCommand) throws -> String
}

/// Runs system commands such as Mission Control.
@MainActor
public protocol SystemCommandService {
    /// Performs `command`. Returns how it was done, such as "Dock notification …".
    func perform(_ command: SystemCommand) async throws -> String
}

/// What the dispatcher checks before running an action.
@MainActor
public protocol PermissionReading {
    /// Whether the process may post events and use the Accessibility API.
    var isAccessibilityTrusted: Bool { get }
    /// Whether Secure Input is on.
    var isSecureInputEnabled: Bool { get }
}

/// An action failure with a message.
public struct ActionError: Error, CustomStringConvertible, Sendable {
    /// The message.
    public let description: String

    /// Creates an error.
    public init(_ description: String) {
        self.description = description
    }
}
