import ConfigModel
import ConfigStore
import Foundation

/// The gesture types the editor offers, grouped by family (docs/07 §3.2).
public enum GestureKind: String, CaseIterable, Identifiable, Sendable {
    case tap, doubleTap, longPress, tipTap, click, doubleClick, longClick, swipe, edgeSwipe, slide, pinch, rotate

    /// A gesture family, a section of the gesture menu.
    public enum Family: String, CaseIterable, Identifiable, Sendable {
        case taps = "Taps"
        case clicks = "Clicks"
        case swipes = "Swipes"
        case continuous = "Continuous"

        /// The family's identity.
        public var id: String { rawValue }

        /// The kinds in this family.
        public var kinds: [GestureKind] { GestureKind.allCases.filter { $0.family == self } }
    }

    /// The kind's identity.
    public var id: String { rawValue }

    /// The family the kind belongs to.
    public var family: Family {
        switch self {
        case .tap, .doubleTap, .longPress, .tipTap: .taps
        case .click, .doubleClick, .longClick: .clicks
        case .swipe, .edgeSwipe: .swipes
        case .slide, .pinch, .rotate: .continuous
        }
    }

    /// The menu title.
    public var title: String {
        switch self {
        case .tap: "Tap"
        case .doubleTap: "Double Tap"
        case .longPress: "Long Press"
        case .tipTap: "Tip Tap"
        case .click: "Click"
        case .doubleClick: "Double Click"
        case .longClick: "Long Click"
        case .swipe: "Swipe"
        case .edgeSwipe: "Edge Swipe"
        case .slide: "Slide"
        case .pinch: "Pinch"
        case .rotate: "Rotate"
        }
    }

    /// The kind of `gesture`, or `nil` for an unsupported one.
    public init?(_ gesture: Gesture) {  // swiftlint:disable:this cyclomatic_complexity
        switch gesture {
        case .tap: self = .tap
        case .doubleTap: self = .doubleTap
        case .longPress: self = .longPress
        case .tipTap: self = .tipTap
        case .click: self = .click
        case .doubleClick: self = .doubleClick
        case .longClick: self = .longClick
        case .swipe: self = .swipe
        case .edgeSwipe: self = .edgeSwipe
        case .slide: self = .slide
        case .pinch: self = .pinch
        case .rotate: self = .rotate
        case .unsupported: return nil
        }
    }

    /// A gesture of this kind, keeping what it can of `current` (such as the direction).
    public func gesture(from current: Gesture) -> Gesture {  // swiftlint:disable:this cyclomatic_complexity
        var direction = Direction.up
        if case .swipe(let old) = current { direction = old }
        if case .edgeSwipe(_, let old) = current { direction = old }
        switch self {
        case .tap: return .tap
        case .doubleTap: return .doubleTap
        case .longPress: return .longPress(repeatIntervalMs: nil)
        case .tipTap: return .tipTap(side: .right)
        case .click: return .click
        case .doubleClick: return .doubleClick
        case .longClick: return .longClick(repeatIntervalMs: nil)
        case .swipe: return .swipe(direction: direction)
        case .edgeSwipe:
            let edge = EdgeDirections.edge(awayFrom: direction)
            return .edgeSwipe(edge: edge, direction: direction)
        case .slide: return .slide(axis: .vertical, invert: false)
        case .pinch: return .pinch(direction: .inward, continuous: false)
        case .rotate: return .rotate(direction: .clockwise, continuous: false)
        }
    }

    /// The fewest fingers the gesture needs (docs/06 §3).
    public var minimumFingers: Int {
        switch self {
        case .pinch, .rotate, .tipTap: 2
        default: 1
        }
    }
}

/// Helpers for edge-swipe directions.
public enum EdgeDirections {
    /// The edge a swipe in `direction` naturally starts from (a swipe up starts at the bottom).
    public static func edge(awayFrom direction: Direction) -> Edge {
        switch direction {
        case .up, .upLeft, .upRight: .bottom
        case .down, .downLeft, .downRight: .top
        case .left: .right
        case .right: .left
        }
    }
}

/// The action types the editor offers, grouped by category (docs/07 §3.2).
public enum ActionKind: String, CaseIterable, Identifiable, Sendable {
    case mouseClick, keyShortcut, systemKey, adjust, stepped, system, openApp, openURL, openFile, shortcut
    case appleScript, shell, window, sequence, none

    /// A section of the action menu.
    public enum Category: String, CaseIterable, Identifiable, Sendable {
        case mouse = "Mouse"
        case keyboard = "Keyboard"
        case mediaAndSystem = "Media & System"
        case open = "Open"
        case scripts = "Scripts"
        case window = "Window"
        case other = "Other"

        /// The category's identity.
        public var id: String { rawValue }

        /// The kinds in this category.
        public var kinds: [ActionKind] { ActionKind.allCases.filter { $0.category == self } }
    }

    /// The kind's identity.
    public var id: String { rawValue }

    /// The category the kind belongs to.
    public var category: Category {
        switch self {
        case .mouseClick: .mouse
        case .keyShortcut, .systemKey: .keyboard
        case .adjust, .stepped, .system: .mediaAndSystem
        case .openApp, .openURL, .openFile: .open
        case .shortcut, .appleScript, .shell: .scripts
        case .window: .window
        case .sequence, .none: .other
        }
    }

    /// The menu title.
    public var title: String {
        switch self {
        case .mouseClick: "Mouse Click"
        case .keyShortcut: "Keyboard Shortcut"
        case .systemKey: "Media Key"
        case .adjust: "Adjust (continuous)"
        case .stepped: "Stepped Actions"
        case .system: "System Command"
        case .openApp: "Open App"
        case .openURL: "Open URL"
        case .openFile: "Open File"
        case .shortcut: "Run Shortcut"
        case .appleScript: "AppleScript"
        case .shell: "Shell Command"
        case .window: "Window"
        case .sequence: "Sequence"
        case .none: "Do Nothing"
        }
    }

    /// The SF Symbol of the kind.
    public var symbol: String { RulePresentation.symbol(defaultAction) }

    /// The kind of `action`, or `nil` for an unsupported one.
    public init?(_ action: Action) {
        guard case .unsupported = action else {
            self.init(rawValue: action.typeName)
            return
        }
        return nil
    }

    /// A new action of this kind with sensible defaults.
    public var defaultAction: Action {
        switch self {
        case .mouseClick: .mouseClick(button: .middle, count: 1, modifiers: [])
        case .keyShortcut: .keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W")
        case .systemKey: .systemKey(key: .playPause, fine: false)
        case .adjust: .adjust(target: .volume, fine: false, invert: false)
        case .stepped:
            .stepped(
                increase: .systemKey(key: .volumeUp, fine: false), decrease: .systemKey(key: .volumeDown, fine: false))
        case .system: .system(command: .missionControl)
        case .openApp: .openApp(bundleID: "com.apple.Terminal", toggle: false)
        case .openURL: .openURL(url: URL(string: "https://www.apple.com") ?? URL(fileURLWithPath: "/"))
        case .openFile: .openFile(path: "~/Downloads", withAppBundleID: nil)
        case .shortcut: .shortcut(name: "My Shortcut")
        case .appleScript: .appleScript(source: "display notification \"Hello from Magic Touch\"")
        case .shell: .shell(command: "say hello", shell: "/bin/zsh", timeoutSec: 10)
        case .window: .window(command: .leftHalf)
        case .sequence: .sequence(steps: [.keyShortcut(keyCode: 8, modifiers: [.cmd], display: "⌘C")], delayMs: 50)
        case .none: .none
        }
    }
}

/// Turns recorded key events into shortcuts (the editor's shortcut recorder).
public enum ShortcutRecording {
    /// `NSEvent.ModifierFlags` raw values (device independent).
    public enum Flag {
        /// Shift.
        public static let shift: UInt = 1 << 17
        /// Control.
        public static let control: UInt = 1 << 18
        /// Option.
        public static let option: UInt = 1 << 19
        /// Command.
        public static let command: UInt = 1 << 20
        /// Function (also set by arrow, function and navigation keys).
        public static let function: UInt = 1 << 23
    }

    /// Keys that set the function flag on their own: arrows, F1–F20 and the navigation keys.
    static let impliesFunction: Set<UInt16> = Set([123, 124, 125, 126, 115, 116, 117, 119, 121])
        .union([122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90])

    /// The modifiers of a key-down event with key code `keyCode` and modifier flags `flags`.
    public static func modifiers(keyCode: UInt16, flags: UInt) -> [Modifier] {
        var modifiers: [Modifier] = []
        if flags & Flag.control != 0 { modifiers.append(.ctrl) }
        if flags & Flag.option != 0 { modifiers.append(.opt) }
        if flags & Flag.shift != 0 { modifiers.append(.shift) }
        if flags & Flag.command != 0 { modifiers.append(.cmd) }
        if flags & Flag.function != 0 && !impliesFunction.contains(keyCode) { modifiers.append(.fn) }
        return modifiers
    }

    /// The shortcut for a key-down event, or `nil` for a key the readable syntax cannot name.
    public static func shortcut(keyCode: UInt16, flags: UInt) -> KeyShortcut? {
        let modifiers = modifiers(keyCode: keyCode, flags: flags)
        guard let keys = KeyShortcutParser.keysString(keyCode: keyCode, modifiers: modifiers) else { return nil }
        return try? KeyShortcutParser.parse(keys)
    }
}
