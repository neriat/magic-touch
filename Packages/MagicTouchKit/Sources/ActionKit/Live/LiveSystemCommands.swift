import AppKit
import ConfigModel

/// Runs system commands (docs/05 §2.5): Dock notifications first, then key or app fallbacks.
@MainActor
public final class LiveSystemCommands: SystemCommandService {
    private let poster: any EventPoster

    /// Creates the service. Key-based commands are posted through `poster`.
    public init(poster: any EventPoster) {
        self.poster = poster
    }

    // swiftlint:disable cyclomatic_complexity
    /// Performs `command`, preferring Dock notifications and falling back to keys or apps.
    public func perform(_ command: SystemCommand) async throws -> String {
        if let shortcut = Self.keyShortcut(command) {
            return try keys(shortcut.keyCode, shortcut.modifiers, shortcut.display) + Self.warning(command)
        }
        switch command {
        case .missionControl:
            if DockBridge.post(DockBridge.missionControl) { return "Dock notification \(DockBridge.missionControl)" }
            return try await openApp(at: "/System/Applications/Mission Control.app")
        case .appExpose:
            if DockBridge.post(DockBridge.appExpose) { return "Dock notification \(DockBridge.appExpose)" }
            return try keys(125, [.ctrl], "⌃↓")
        case .showDesktop:
            if DockBridge.post(DockBridge.showDesktop) { return "Dock notification \(DockBridge.showDesktop)" }
            return try keys(103, [], "F11")
        case .launchpad:
            for path in ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
            where FileManager.default.fileExists(atPath: path) {
                return try await openApp(at: path)
            }
            throw ActionError("neither Apps.app nor Launchpad.app exists")
        case .sleepDisplay:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["displaysleepnow"]
            try process.run()
            return "ran pmset displaysleepnow"
        case .siri:
            return try await openApp(at: "/System/Applications/Siri.app")
        default:
            throw ActionError("unsupported system command \"\(command.name)\"")
        }
    }
    // swiftlint:enable cyclomatic_complexity

    // swiftlint:disable cyclomatic_complexity
    /// The shortcut of a key-based command (docs/05 §2.5), or `nil`.
    static func keyShortcut(_ command: SystemCommand) -> KeyStroke? {
        switch command {
        case .notificationCenter: return KeyStroke(keyCode: 45, modifiers: [.fn], display: "fn N")
        case .spotlight: return KeyStroke(keyCode: 49, modifiers: [.cmd], display: "⌘Space")
        case .nextSpace: return KeyStroke(keyCode: 124, modifiers: [.ctrl], display: "⌃→")
        case .previousSpace: return KeyStroke(keyCode: 123, modifiers: [.ctrl], display: "⌃←")
        case .switchToSpace(let space):
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            guard (1...9).contains(space) else { return nil }
            return KeyStroke(keyCode: digits[space - 1], modifiers: [.ctrl], display: "⌃\(space)")
        case .lockScreen: return KeyStroke(keyCode: 12, modifiers: [.ctrl, .cmd], display: "⌃⌘Q")
        case .screenshot(.interactive): return KeyStroke(keyCode: 23, modifiers: [.shift, .cmd], display: "⇧⌘5")
        case .screenshot(.selection): return KeyStroke(keyCode: 21, modifiers: [.shift, .cmd], display: "⇧⌘4")
        case .screenshot(.fullScreen): return KeyStroke(keyCode: 20, modifiers: [.shift, .cmd], display: "⇧⌘3")
        // Best effort: the dictation key on Apple keyboards.
        case .dictation: return KeyStroke(keyCode: 176, modifiers: [], display: "dictation key")
        case .forceQuitDialog: return KeyStroke(keyCode: 53, modifiers: [.opt, .cmd], display: "⌥⌘⎋")
        default: return nil
        }
    }
    // swiftlint:enable cyclomatic_complexity

    private static func warning(_ command: SystemCommand) -> String {
        switch command {
        case .nextSpace: hotKeyWarning(id: SymbolicHotKeys.moveRightSpace, name: "Move right a space")
        case .previousSpace: hotKeyWarning(id: SymbolicHotKeys.moveLeftSpace, name: "Move left a space")
        case .switchToSpace(let space): hotKeyWarning(id: 117 + space, name: "Switch to Desktop \(space)")
        default: ""
        }
    }

    private func keys(_ keyCode: UInt16, _ modifiers: [Modifier], _ display: String) throws -> String {
        try poster.post(SyntheticEvent.keyPress(keyCode, modifiers: modifiers))
        return "posted \(display)"
    }

    private func openApp(at path: String) async throws -> String {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
        return "opened \(path)"
    }

    /// " (warning: …)" when the symbolic hotkey is turned off in System Settings.
    static func hotKeyWarning(id: Int, name: String) -> String {
        SymbolicHotKeys.isEnabled(id) == false
            ? " (warning: the \"\(name)\" shortcut is off in System Settings ▸ Keyboard ▸ Keyboard Shortcuts)" : ""
    }
}

/// Reads `com.apple.symbolichotkeys` (docs/05 §2.5).
public enum SymbolicHotKeys {
    /// Move left a space.
    public static let moveLeftSpace = 79
    /// Move right a space.
    public static let moveRightSpace = 81

    /// Whether hotkey `id` is enabled, or `nil` when the preference has no entry for it.
    public static func isEnabled(_ id: Int) -> Bool? {
        let domain = UserDefaults(suiteName: "com.apple.symbolichotkeys")
        guard let keys = domain?.dictionary(forKey: "AppleSymbolicHotKeys"),
            let entry = keys[String(id)] as? [String: Any]
        else { return nil }
        if let enabled = entry["enabled"] as? Bool { return enabled }
        if let enabled = entry["enabled"] as? Int { return enabled != 0 }
        return nil
    }
}

/// A key with modifiers, as posted by a key-based system command.
struct KeyStroke {
    var keyCode: UInt16
    var modifiers: [Modifier]
    var display: String
}
