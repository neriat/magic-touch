/// A system command (docs/05 §2.5).
///
/// Commands without parameters encode as a plain string, such as `"missionControl"`.
/// Commands with parameters encode as an object keyed by `"type"`:
/// `{ "type": "switchToSpace", "space": 2 }` and `{ "type": "screenshot", "kind": "selection" }`.
/// Unknown commands decode to ``unsupported(raw:)`` and encode back unchanged.
public enum SystemCommand: Codable, Sendable, Hashable {
    /// Mission Control.
    case missionControl
    /// App Exposé.
    case appExpose
    /// Show Desktop.
    case showDesktop
    /// The Apps launcher (Launchpad on older systems).
    case launchpad
    /// Notification Center.
    case notificationCenter
    /// Spotlight.
    case spotlight
    /// Move one Space right.
    case nextSpace
    /// Move one Space left.
    case previousSpace
    /// Switch to Space 1…9.
    case switchToSpace(Int)
    /// Lock the screen.
    case lockScreen
    /// Put the display to sleep.
    case sleepDisplay
    /// Take a screenshot.
    case screenshot(ScreenshotKind)
    /// Start dictation.
    case dictation
    /// Open Siri.
    case siri
    /// The Force Quit dialog.
    case forceQuitDialog
    /// A command this version does not know. Kept as raw JSON.
    case unsupported(raw: JSONValue)

    /// The screenshot variant.
    public enum ScreenshotKind: String, Codable, Sendable, Hashable, CaseIterable {
        /// The screenshot toolbar (⇧⌘5).
        case interactive
        /// A selection (⇧⌘4).
        case selection
        /// The whole screen (⇧⌘3).
        case fullScreen
    }

    /// Every command without parameters, by its JSON name.
    static let simpleCommands: [String: SystemCommand] = [
        "missionControl": .missionControl, "appExpose": .appExpose, "showDesktop": .showDesktop,
        "launchpad": .launchpad, "notificationCenter": .notificationCenter, "spotlight": .spotlight,
        "nextSpace": .nextSpace, "previousSpace": .previousSpace, "lockScreen": .lockScreen,
        "sleepDisplay": .sleepDisplay, "dictation": .dictation, "siri": .siri, "forceQuitDialog": .forceQuitDialog,
    ]

    /// The JSON name of the command.
    public var name: String {
        switch self {
        case .missionControl: "missionControl"
        case .appExpose: "appExpose"
        case .showDesktop: "showDesktop"
        case .launchpad: "launchpad"
        case .notificationCenter: "notificationCenter"
        case .spotlight: "spotlight"
        case .nextSpace: "nextSpace"
        case .previousSpace: "previousSpace"
        case .switchToSpace: "switchToSpace"
        case .lockScreen: "lockScreen"
        case .sleepDisplay: "sleepDisplay"
        case .screenshot: "screenshot"
        case .dictation: "dictation"
        case .siri: "siri"
        case .forceQuitDialog: "forceQuitDialog"
        case .unsupported(let raw):
            if case .string(let name) = raw { name } else { raw.typeName ?? "unsupported" }
        }
    }

    /// Decodes the command from a string or a `"type"`-keyed object.
    public init(from decoder: any Decoder) throws {
        let raw = try JSONValue(from: decoder)
        if case .string(let name) = raw {
            self = Self.simpleCommands[name] ?? .unsupported(raw: raw)
            return
        }
        self = try decodeUnion(from: decoder, unsupported: SystemCommand.unsupported(raw:)) { type, container in
            switch type {
            case "switchToSpace": return .switchToSpace(try container.decode(Int.self, forKey: "space"))
            case "screenshot": return .screenshot(try container.decode(ScreenshotKind.self, forKey: "kind"))
            default: return Self.simpleCommands[type]
            }
        }
    }

    /// Encodes the command as a string, or as an object when it has parameters.
    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .unsupported(let raw):
            try raw.encode(to: encoder)
        case .switchToSpace(let space):
            var container = encoder.container(keyedBy: AnyCodingKey.self)
            try container.encode(name, forKey: "type")
            try container.encode(space, forKey: "space")
        case .screenshot(let kind):
            var container = encoder.container(keyedBy: AnyCodingKey.self)
            try container.encode(name, forKey: "type")
            try container.encode(kind, forKey: "kind")
        default:
            var container = encoder.singleValueContainer()
            try container.encode(name)
        }
    }
}
