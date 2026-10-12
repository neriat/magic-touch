import ConfigModel
import Synchronization

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The value Magic Touch writes to `eventSourceUserData` of every event it posts ("MTCH").
/// The event suppressor lets these events through, and `mtctl watch-events` finds them by it.
public let MagicTouchMarker: Int64 = 0x4D54_4348  // swiftlint:disable:this identifier_name

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The `eventSourceUserData` of the scroll events `mtctl probe scroll` posts for the suppression
/// test ("MTTE"). They are **not** Magic Touch's own events, so the app's event tap treats them
/// like the user's input; `mtctl watch-events --swallow` drops them, so none reaches an app.
public let MagicTouchTestMarker: Int64 = 0x4D54_5445  // swiftlint:disable:this identifier_name

/// An input event Magic Touch posts, as a value (docs/05 §5). The live ``CGEventPoster`` turns
/// it into a `CGEvent`; tests compare lists of them with ``RecordingEventPoster``.
public enum SyntheticEvent: Sendable, Hashable, CustomStringConvertible {
    /// A mouse button press or release at the cursor.
    case mouse(button: MouseButton, down: Bool, clickState: Int, modifiers: [Modifier])
    /// A key press or release.
    case key(keyCode: UInt16, down: Bool, modifiers: [Modifier])
    /// A media or system key (an `NSSystemDefined` event, subtype 8).
    case systemKey(SystemKey, down: Bool, fine: Bool)
    /// A scroll by whole lines.
    case scroll(vertical: Int32, horizontal: Int32)

    /// The mouse button number (`kCGMouseEventButtonNumber`): left 0, right 1, middle 2, back 3,
    /// forward 4.
    public static func buttonNumber(_ button: MouseButton) -> Int64 {
        switch button {
        case .left: 0
        case .right: 1
        case .middle: 2
        case .back: 3
        case .forward: 4
        }
    }

    /// The `NX_KEYTYPE_*` code of a system key (docs/05 §2.3).
    public static func nxKeyType(_ key: SystemKey) -> Int32 {  // swiftlint:disable:this cyclomatic_complexity
        switch key {
        case .volumeUp: 0
        case .volumeDown: 1
        case .brightnessUp: 2
        case .brightnessDown: 3
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        case .fastForward: 19
        case .rewind: 20
        case .keyboardBacklightUp: 21
        case .keyboardBacklightDown: 22
        }
    }

    /// A down/up pair for each click of a mouse click with `count` clicks.
    public static func click(_ button: MouseButton, count: Int = 1, modifiers: [Modifier] = []) -> [SyntheticEvent] {
        let ordered = Modifier.canonical(modifiers)
        return (1...max(1, min(count, 3))).flatMap { click in
            [
                SyntheticEvent.mouse(button: button, down: true, clickState: click, modifiers: ordered),
                .mouse(button: button, down: false, clickState: click, modifiers: ordered),
            ]
        }
    }

    /// A key press: down, then up.
    public static func keyPress(_ keyCode: UInt16, modifiers: [Modifier] = []) -> [SyntheticEvent] {
        let ordered = Modifier.canonical(modifiers)
        return [
            .key(keyCode: keyCode, down: true, modifiers: ordered),
            .key(keyCode: keyCode, down: false, modifiers: ordered),
        ]
    }

    /// A system key press: down, then up.
    public static func systemKeyPress(_ key: SystemKey, fine: Bool = false) -> [SyntheticEvent] {
        [.systemKey(key, down: true, fine: fine), .systemKey(key, down: false, fine: fine)]
    }

    /// A readable form, such as `otherMouseDown button=2 click=1` or `keyDown 13 ⌘`.
    public var description: String {
        switch self {
        case .mouse(let button, let down, let clickState, let modifiers):
            let type: String
            switch button {
            case .left: type = down ? "leftMouseDown" : "leftMouseUp"
            case .right: type = down ? "rightMouseDown" : "rightMouseUp"
            default: type = down ? "otherMouseDown" : "otherMouseUp"
            }
            let flags = modifiers.isEmpty ? "" : " " + modifiers.map(\.rawValue).joined(separator: "+")
            return "\(type) button=\(Self.buttonNumber(button)) click=\(clickState)\(flags)"
        case .key(let keyCode, let down, let modifiers):
            let flags = modifiers.isEmpty ? "" : " " + modifiers.map(\.rawValue).joined(separator: "+")
            return "\(down ? "keyDown" : "keyUp") keyCode=\(keyCode)\(flags)"
        case .systemKey(let key, let down, let fine):
            return "systemDefined \(key.rawValue) \(down ? "down" : "up")\(fine ? " fine" : "")"
        case .scroll(let vertical, let horizontal):
            return "scrollWheel lines=(\(vertical),\(horizontal))"
        }
    }
}

extension Modifier {
    /// `modifiers` without duplicates, in the order ctrl, opt, shift, cmd, fn.
    public static func canonical(_ modifiers: [Modifier]) -> [Modifier] {
        let order: [Modifier] = [.ctrl, .opt, .shift, .cmd, .fn]
        return order.filter { modifiers.contains($0) }
    }
}

/// Posts synthetic events.
public protocol EventPoster: Sendable {
    /// Posts `events` in order.
    func post(_ events: [SyntheticEvent]) throws
}

/// An ``EventPoster`` that only records what it was asked to post. For tests and dry runs.
public final class RecordingEventPoster: EventPoster {
    private let storage = Mutex<[SyntheticEvent]>([])

    /// Creates an empty recorder.
    public init() {}

    /// Everything posted so far.
    public var events: [SyntheticEvent] { storage.withLock { $0 } }

    /// Records `events`.
    public func post(_ events: [SyntheticEvent]) {
        storage.withLock { $0.append(contentsOf: events) }
    }

    /// Forgets everything posted so far.
    public func reset() {
        storage.withLock { $0.removeAll() }
    }
}
