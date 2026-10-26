import ConfigModel
import Foundation

/// Text and SF Symbols for rules in the editor (docs/07 §2, §3.1).
public enum RulePresentation {
    /// A compact trigger chip such as `2·↕ Right Edge` or `3·tap`.
    public static func triggerChip(_ trigger: Trigger, zones: [Zone]) -> String {
        let chip = "\(trigger.fingers)·\(glyph(trigger.gesture))"
        guard let zone = zoneName(trigger.zoneID, zones: zones) else { return chip }
        return "\(chip) \(zone)"
    }

    /// The zone's name, or `nil` for the Whole Pad.
    public static func zoneName(_ zoneID: UUID?, zones: [Zone]) -> String? {
        guard let zoneID else { return nil }
        return ZoneLookup.zone(zoneID, in: zones)?.name ?? "?"
    }

    /// A short glyph for a gesture: `tap`, `double-tap`, `hold`, `↑`, `⇥↑`, `↕`, `pinch in`, `↻`, `tip ←`.
    public static func glyph(_ gesture: Gesture) -> String {  // swiftlint:disable:this cyclomatic_complexity
        switch gesture {
        case .tap: "tap"
        case .doubleTap: "double-tap"
        case .longPress: "hold"
        case .swipe(let direction): direction.symbol
        case .edgeSwipe(let edge, let direction): "\(edgeGlyph(edge))\(direction.symbol)"
        case .slide(let axis, _): axis == .vertical ? "↕" : "↔"
        case .pinch(let direction, _): direction == .inward ? "pinch in" : "pinch out"
        case .rotate(let direction, _): direction == .clockwise ? "↻" : "↺"
        case .tipTap(let side): side == .left ? "tip ←" : "tip →"
        case .click: "click"
        case .doubleClick: "double-click"
        case .longClick: "long click"
        case .unsupported: "?"
        }
    }

    private static func edgeGlyph(_ edge: Edge) -> String {
        switch edge {
        case .left: "⇤"
        case .right: "⇥"
        case .top: "⤒"
        case .bottom: "⤓"
        }
    }

    /// The gesture's icon (docs/07 §2): an SF Symbol, or for the hand gestures one of the app's own
    /// `mt.hand…` custom symbols (docs/07 §0.1); the app draws every hand itself.
    public static func symbol(_ gesture: Gesture) -> String {  // swiftlint:disable:this cyclomatic_complexity
        switch gesture {
        case .tap, .doubleTap: "mt.hand.fired"
        case .longPress: "mt.hand.hold"
        case .swipe(let direction):
            switch direction {
            case .up: "arrow.up"
            case .down: "arrow.down"
            case .left: "arrow.left"
            case .right: "arrow.right"
            case .upLeft: "arrow.up.left"
            case .upRight: "arrow.up.right"
            case .downLeft: "arrow.down.left"
            case .downRight: "arrow.down.right"
            }
        case .edgeSwipe: "rectangle.righthalf.inset.filled.arrow.right"
        case .slide: "slider.vertical.3"
        case .pinch: "arrow.down.right.and.arrow.up.left"
        case .rotate: "arrow.trianglehead.2.clockwise.rotate.90"
        case .tipTap: "mt.hand.tiptap"
        case .click: "cursorarrow.click"
        case .doubleClick: "cursorarrow.click.2"
        case .longClick: "cursorarrow.click.badge.clock"
        case .unsupported: "questionmark.circle"
        }
    }

    /// A noun phrase for the gesture, such as "tap", "swipe up" or "slide".
    public static func gestureNoun(_ gesture: Gesture) -> String {  // swiftlint:disable:this cyclomatic_complexity
        switch gesture {
        case .tap: "tap"
        case .doubleTap: "double-tap"
        case .longPress: "long-press"
        case .swipe(let direction): "swipe \(words(direction.rawValue))"
        case .edgeSwipe(let edge, let direction): "\(edge.rawValue)-edge swipe \(words(direction.rawValue))"
        case .slide(let axis, _): axis == .vertical ? "slide" : "horizontal slide"
        case .pinch(let direction, _): direction == .inward ? "pinch in" : "pinch out"
        case .rotate(let direction, _): direction == .clockwise ? "rotate clockwise" : "rotate counter-clockwise"
        case .tipTap(let side): "tip-tap \(side.rawValue)"
        case .click: "click"
        case .doubleClick: "double-click"
        case .longClick: "long click"
        case .unsupported: gesture.typeName
        }
    }

    /// The name the editor gives a rule until the user types one, such as
    /// "2-finger slide on Right Edge → Volume".
    public static func autoName(for rule: Rule, zones: [Zone]) -> String {
        let place = zoneName(rule.trigger.zoneID, zones: zones).map { " on \($0)" } ?? ""
        return
            "\(rule.trigger.fingers)-finger \(gestureNoun(rule.trigger.gesture))\(place) → \(actionLabel(rule.action))"
    }

    // MARK: Actions

    /// A short label such as "Middle Click", "⌘W", "Volume", "Mission Control" or "Terminal".
    public static func actionLabel(_ action: Action) -> String {  // swiftlint:disable:this cyclomatic_complexity
        switch action {
        case .none: "Nothing"
        case .mouseClick(let button, let count, _):
            "\(count == 2 ? "Double " : count == 3 ? "Triple " : "")\(title(button.rawValue)) Click"
        case .keyShortcut(let keyCode, _, let display): display.isEmpty ? "Key \(keyCode)" : display
        case .systemKey(let key, _): title(key.rawValue)
        case .adjust(let target, _, _): title(target.rawValue)
        case .stepped: "Stepped"
        case .system(let command): systemCommandTitle(command)
        case .openApp(let bundleID, _): appName(bundleID)
        case .openURL(let url): url.host() ?? url.absoluteString
        case .openFile(let path, _): (path as NSString).lastPathComponent
        case .shortcut(let name): name
        case .appleScript: "AppleScript"
        case .shell: "Shell"
        case .window(let command): title(command.rawValue)
        case .sequence(let steps, _): "Sequence (\(steps.count))"
        case .unsupported: "Unsupported"
        }
    }

    /// The action's SF Symbol.
    public static func symbol(_ action: Action) -> String {  // swiftlint:disable:this cyclomatic_complexity
        switch action {
        case .none: "nosign"
        case .mouseClick: "computermouse"
        case .keyShortcut: "keyboard"
        case .systemKey(let key, _): systemKeySymbol(key)
        case .adjust(let target, _, _): adjustSymbol(target)
        case .stepped: "plusminus"
        case .system: "rectangle.3.group"
        case .openApp: "app.badge"
        case .openURL: "link"
        case .openFile: "doc"
        case .shortcut: "square.2.layers.3d"
        case .appleScript: "applescript"
        case .shell: "terminal"
        case .window: "macwindow"
        case .sequence: "list.number"
        case .unsupported: "questionmark.circle"
        }
    }

    private static func systemKeySymbol(_ key: SystemKey) -> String {
        switch key {
        case .volumeUp, .volumeDown: "speaker.wave.2"
        case .mute: "speaker.slash"
        case .brightnessUp, .brightnessDown: "sun.max"
        case .keyboardBacklightUp, .keyboardBacklightDown: "light.max"
        case .playPause: "playpause"
        case .next, .fastForward: "forward"
        case .previous, .rewind: "backward"
        }
    }

    private static func adjustSymbol(_ target: AdjustTarget) -> String {
        switch target {
        case .volume: "speaker.wave.2"
        case .brightness: "sun.max"
        case .keyboardBacklight: "light.max"
        case .scrollVertical: "arrow.up.and.down"
        case .scrollHorizontal: "arrow.left.and.right"
        case .zoom: "plus.magnifyingglass"
        case .tabs: "square.on.square"
        case .spaces: "rectangle.split.3x1"
        }
    }

    /// A system command's title, such as "Mission Control" or "Switch to Space 2".
    public static func systemCommandTitle(_ command: SystemCommand) -> String {
        switch command {
        case .appExpose: "App Exposé"
        case .launchpad: "Apps"
        case .switchToSpace(let space): "Switch to Space \(space)"
        case .screenshot(let kind): "Screenshot (\(title(kind.rawValue)))"
        case .forceQuitDialog: "Force Quit"
        case .unsupported: "Unsupported Command"
        default: title(command.name)
        }
    }

    /// The app name for a bundle ID: the installed app's name, else the last part of the ID.
    public static func appName(_ bundleID: String) -> String {
        bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// "missionControl" → "Mission Control", "upLeft" → "Up Left".
    public static func title(_ camelCase: String) -> String {
        var result = ""
        for character in camelCase {
            if character.isUppercase && !result.isEmpty { result += " " }
            result.append(character)
        }
        return result.prefix(1).uppercased() + result.dropFirst()
    }

    /// "upLeft" → "up-left".
    static func words(_ camelCase: String) -> String {
        title(camelCase).lowercased().replacingOccurrences(of: " ", with: "-")
    }
}
