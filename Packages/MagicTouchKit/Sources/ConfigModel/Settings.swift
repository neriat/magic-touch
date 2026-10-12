/// App-wide settings (docs/06 §2). Missing keys decode to their defaults.
public struct Settings: Codable, Sendable, Hashable {
    /// Global recognition thresholds (docs/04 §5.1).
    public var thresholds = Thresholds()
    /// Launch at login. Mirrored with the `SMAppService` status.
    public var launchAtLogin = false
    /// Show the menu-bar icon.
    public var showMenuBarIcon = true
    /// Show a Dock icon.
    public var showDockIcon = false
    /// The HUD shown when a gesture fires.
    public var hud = HUDSettings()
    /// Haptic feedback on Force Touch trackpads.
    public var haptics = true
    /// A short sound when a gesture fires.
    public var sound = false
    /// Exclude palms from the finger count (docs/04 §3).
    public var palmRejection = true
    /// Ignore sessions that start this soon after a key press. 0 is off.
    public var ignoreAfterTypingMs = 0
    /// Devices the user turned off.
    public var disabledDeviceIDs: [UInt64] = []
    /// Recognize gestures but do not run actions.
    public var globalDryRun = false
    /// The KeyboardShortcuts name of the pause shortcut.
    public var pauseShortcutName: String?
    /// The log level.
    public var logLevel: LogLevel = .info

    /// Creates settings with the default values.
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case thresholds, launchAtLogin, showMenuBarIcon, showDockIcon, hud, haptics, sound, palmRejection
        case ignoreAfterTypingMs, disabledDeviceIDs, globalDryRun, pauseShortcutName, logLevel
    }

    /// Decodes settings. Missing keys keep their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let decoded = try container.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        try read(.thresholds, &thresholds)
        try read(.launchAtLogin, &launchAtLogin)
        try read(.showMenuBarIcon, &showMenuBarIcon)
        try read(.showDockIcon, &showDockIcon)
        try read(.hud, &hud)
        try read(.haptics, &haptics)
        try read(.sound, &sound)
        try read(.palmRejection, &palmRejection)
        try read(.ignoreAfterTypingMs, &ignoreAfterTypingMs)
        try read(.disabledDeviceIDs, &disabledDeviceIDs)
        try read(.globalDryRun, &globalDryRun)
        pauseShortcutName = try container.decodeIfPresent(String.self, forKey: .pauseShortcutName)
        try read(.logLevel, &logLevel)
    }
}

/// HUD settings (docs/07 §8).
public struct HUDSettings: Codable, Sendable, Hashable {
    /// Where the HUD appears.
    public enum Position: String, Codable, Sendable, Hashable, CaseIterable {
        /// Bottom center of the screen.
        case bottom
        /// Top center of the screen.
        case top
        /// Next to the pointer.
        case nearCursor
    }

    /// The HUD size.
    public enum Size: String, Codable, Sendable, Hashable, CaseIterable {
        /// Small.
        case small
        /// Regular.
        case regular
        /// Large.
        case large
    }

    /// Whether the HUD is shown.
    public var enabled = true
    /// Where the HUD appears.
    public var position: Position = .bottom
    /// The HUD size.
    public var size: Size = .regular
    /// Show dry-run triggers.
    public var showDryRun = true
    /// Show action errors.
    public var showErrors = false

    /// Creates HUD settings with the default values.
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, position, size, showDryRun, showErrors
    }

    /// Decodes HUD settings. Missing keys keep their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let decoded = try container.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        try read(.enabled, &enabled)
        try read(.position, &position)
        try read(.size, &size)
        try read(.showDryRun, &showDryRun)
        try read(.showErrors, &showErrors)
    }
}

/// The app's log level.
public enum LogLevel: String, Codable, Sendable, Hashable, CaseIterable {
    /// Everything, including per-session engine traces.
    case debug
    /// Normal operation.
    case info
    /// Notable events only.
    case notice
    /// Errors only.
    case error
}
