import Foundation

/// What happens when a trigger is recognized (docs/05, docs/06 §2).
///
/// M2 defines the types only; ActionKit executes them from M3. Encoded as a discriminated union
/// keyed by `"type"`. Unknown types decode to ``unsupported(raw:)`` and encode back unchanged.
public indirect enum Action: Codable, Sendable, Hashable {
    /// Do nothing. Useful to block a gesture.
    case none
    /// A mouse click at the cursor.
    case mouseClick(button: MouseButton, count: Int, modifiers: [Modifier])
    /// A keyboard shortcut.
    case keyShortcut(keyCode: UInt16, modifiers: [Modifier], display: String)
    /// A media or system key.
    case systemKey(key: SystemKey, fine: Bool)
    /// A continuous adjustment, one step per slide step.
    case adjust(target: AdjustTarget, fine: Bool, invert: Bool)
    /// One action per positive step and another per negative step.
    case stepped(increase: Action, decrease: Action)
    /// A system command such as Mission Control.
    case system(command: SystemCommand)
    /// Launch (or toggle) an app.
    case openApp(bundleID: String, toggle: Bool)
    /// Open a URL.
    case openURL(url: URL)
    /// Open a file or folder, optionally with a specific app.
    case openFile(path: String, withAppBundleID: String?)
    /// Run a Shortcuts shortcut.
    case shortcut(name: String)
    /// Run AppleScript source.
    case appleScript(source: String)
    /// Run a shell command.
    case shell(command: String, shell: String, timeoutSec: Int)
    /// A window-management command.
    case window(command: WindowCommand)
    /// Several actions in order.
    case sequence(steps: [Action], delayMs: Int)
    /// An action type this version does not know. Kept as raw JSON.
    case unsupported(raw: JSONValue)

    /// The JSON `"type"` value.
    public var typeName: String {
        switch self {
        case .none: "none"
        case .mouseClick: "mouseClick"
        case .keyShortcut: "keyShortcut"
        case .systemKey: "systemKey"
        case .adjust: "adjust"
        case .stepped: "stepped"
        case .system: "system"
        case .openApp: "openApp"
        case .openURL: "openURL"
        case .openFile: "openFile"
        case .shortcut: "shortcut"
        case .appleScript: "appleScript"
        case .shell: "shell"
        case .window: "window"
        case .sequence: "sequence"
        case .unsupported(let raw): raw.typeName ?? "unsupported"
        }
    }

    /// Decodes the action from its `"type"` key.
    public init(from decoder: any Decoder) throws {
        self = try decodeUnion(from: decoder, unsupported: Action.unsupported(raw:)) { type, container in
            try Self.decodeKnown(type: type, from: container)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func decodeKnown(type: String, from container: KeyedDecodingContainer<AnyCodingKey>) throws
        -> Action?
    {
        func value<T: Decodable>(_ key: String) throws -> T { try container.decode(T.self, forKey: AnyCodingKey(key)) }
        func optional<T: Decodable>(_ key: String) throws -> T? {
            try container.decodeIfPresent(T.self, forKey: AnyCodingKey(key))
        }
        switch type {
        case "none": return Action.none
        case "mouseClick":
            return .mouseClick(
                button: try value("button"), count: try optional("count") ?? 1,
                modifiers: try optional("modifiers") ?? [])
        case "keyShortcut":
            return .keyShortcut(
                keyCode: try value("keyCode"), modifiers: try optional("modifiers") ?? [],
                display: try optional("display") ?? "")
        case "systemKey": return .systemKey(key: try value("key"), fine: try optional("fine") ?? false)
        case "adjust":
            return .adjust(
                target: try value("target"), fine: try optional("fine") ?? false,
                invert: try optional("invert") ?? false)
        case "stepped": return .stepped(increase: try value("increase"), decrease: try value("decrease"))
        case "system": return .system(command: try value("command"))
        case "openApp": return .openApp(bundleID: try value("bundleID"), toggle: try optional("toggle") ?? false)
        case "openURL": return .openURL(url: try value("url"))
        case "openFile": return .openFile(path: try value("path"), withAppBundleID: try optional("withAppBundleID"))
        case "shortcut": return .shortcut(name: try value("name"))
        case "appleScript": return .appleScript(source: try value("source"))
        case "shell":
            return .shell(
                command: try value("command"), shell: try optional("shell") ?? "/bin/zsh",
                timeoutSec: try optional("timeoutSec") ?? 10)
        case "window": return .window(command: try value("command"))
        case "sequence": return .sequence(steps: try value("steps"), delayMs: try optional("delayMs") ?? 50)
        default: return nil
        }
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Encodes the action with its `"type"` key.
    public func encode(to encoder: any Encoder) throws {
        if case .unsupported(let raw) = self {
            try raw.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encode(typeName, forKey: "type")
        switch self {
        case .none, .unsupported:
            break
        case .mouseClick(let button, let count, let modifiers):
            try container.encode(button, forKey: "button")
            try container.encode(count, forKey: "count")
            try container.encode(modifiers, forKey: "modifiers")
        case .keyShortcut(let keyCode, let modifiers, let display):
            try container.encode(keyCode, forKey: "keyCode")
            try container.encode(modifiers, forKey: "modifiers")
            try container.encode(display, forKey: "display")
        case .systemKey(let key, let fine):
            try container.encode(key, forKey: "key")
            try container.encode(fine, forKey: "fine")
        case .adjust(let target, let fine, let invert):
            try container.encode(target, forKey: "target")
            try container.encode(fine, forKey: "fine")
            try container.encode(invert, forKey: "invert")
        case .stepped(let increase, let decrease):
            try container.encode(increase, forKey: "increase")
            try container.encode(decrease, forKey: "decrease")
        case .system(let command):
            try container.encode(command, forKey: "command")
        case .openApp(let bundleID, let toggle):
            try container.encode(bundleID, forKey: "bundleID")
            try container.encode(toggle, forKey: "toggle")
        case .openURL(let url):
            try container.encode(url, forKey: "url")
        case .openFile(let path, let withAppBundleID):
            try container.encode(path, forKey: "path")
            try container.encodeIfPresent(withAppBundleID, forKey: "withAppBundleID")
        case .shortcut(let name):
            try container.encode(name, forKey: "name")
        case .appleScript(let source):
            try container.encode(source, forKey: "source")
        case .shell(let command, let shell, let timeoutSec):
            try container.encode(command, forKey: "command")
            try container.encode(shell, forKey: "shell")
            try container.encode(timeoutSec, forKey: "timeoutSec")
        case .window(let command):
            try container.encode(command, forKey: "command")
        case .sequence(let steps, let delayMs):
            try container.encode(steps, forKey: "steps")
            try container.encode(delayMs, forKey: "delayMs")
        }
    }
}

// swiftlint:enable cyclomatic_complexity function_body_length

/// A mouse button (docs/05 §2.1).
public enum MouseButton: String, Codable, Sendable, Hashable, CaseIterable {
    /// The primary button.
    case left
    /// The secondary button.
    case right
    /// The middle button (button number 2).
    case middle
    /// Back (button number 3).
    case back
    /// Forward (button number 4).
    case forward
}

/// A keyboard modifier.
public enum Modifier: String, Codable, Sendable, Hashable, CaseIterable {
    /// Command.
    case cmd
    /// Option.
    case opt
    /// Control.
    case ctrl
    /// Shift.
    case shift
    /// Function.
    case fn
}

/// A media or system key (docs/05 §2.3).
public enum SystemKey: String, Codable, Sendable, Hashable, CaseIterable {
    /// Volume up.
    case volumeUp
    /// Volume down.
    case volumeDown
    /// Mute.
    case mute
    /// Brightness up.
    case brightnessUp
    /// Brightness down.
    case brightnessDown
    /// Keyboard backlight up.
    case keyboardBacklightUp
    /// Keyboard backlight down.
    case keyboardBacklightDown
    /// Play or pause.
    case playPause
    /// Next track.
    case next
    /// Previous track.
    case previous
    /// Fast forward.
    case fastForward
    /// Rewind.
    case rewind
}

/// The target of a continuous adjustment (docs/05 §2.4).
public enum AdjustTarget: String, Codable, Sendable, Hashable, CaseIterable {
    /// Output volume.
    case volume
    /// Display brightness.
    case brightness
    /// Keyboard backlight.
    case keyboardBacklight
    /// Vertical scrolling.
    case scrollVertical
    /// Horizontal scrolling.
    case scrollHorizontal
    /// Zoom in and out.
    case zoom
    /// Next and previous tab.
    case tabs
    /// Next and previous Space.
    case spaces
}

/// A window-management command (docs/05 §2.8).
public enum WindowCommand: String, Codable, Sendable, Hashable, CaseIterable {
    /// Left half of the screen.
    case leftHalf
    /// Right half of the screen.
    case rightHalf
    /// Top half of the screen.
    case topHalf
    /// Bottom half of the screen.
    case bottomHalf
    /// Fill the screen.
    case maximize
    /// Center the window.
    case center
    /// Restore the previous frame.
    case restore
    /// Minimize.
    case minimize
    /// Close.
    case close
    /// Toggle full screen.
    case fullscreenToggle
    /// Move to the next display.
    case nextDisplay
}
