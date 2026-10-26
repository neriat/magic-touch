import ConfigModel
import Foundation

extension Gesture {
    /// A short name such as "tap", "swipe ↑" or "edge-swipe → from left".
    public var shortName: String {
        switch self {
        case .tap: "tap"
        case .doubleTap: "double-tap"
        case .longPress(let interval): interval == nil ? "long-press" : "long-press (repeat)"
        case .swipe(let direction): "swipe \(direction.symbol)"
        case .edgeSwipe(let edge, let direction): "edge-swipe \(direction.symbol) from \(edge.rawValue)"
        case .slide(let axis, _): axis == .vertical ? "slide ↕" : "slide ↔"
        case .pinch(let direction, _): "pinch \(direction.rawValue)"
        case .rotate(let direction, _): "rotate \(direction.rawValue)"
        case .tipTap(let side): "tip-tap \(side.rawValue)"
        case .click: "click"
        case .doubleClick: "double-click"
        case .longClick(let interval): interval == nil ? "long click" : "long click (repeat)"
        case .unsupported: "\(typeName) (unsupported)"
        }
    }

    /// A phrase such as "tap", "swipe up" or "slide", for "3-finger tap".
    public var phrase: String {
        switch self {
        case .tap: "tap"
        case .doubleTap: "double-tap"
        case .longPress: "long-press"
        case .swipe(let direction): "swipe \(direction.rawValue)"
        case .edgeSwipe(let edge, let direction): "edge-swipe from \(edge.rawValue) going \(direction.rawValue)"
        case .slide: "slide"
        case .pinch(let direction, _): "pinch \(direction.rawValue)"
        case .rotate(let direction, _): "rotate \(direction.rawValue)"
        case .tipTap(let side): "tip-tap \(side.rawValue)"
        case .click: "click"
        case .doubleClick: "double click"
        case .longClick: "long click"
        case .unsupported: typeName
        }
    }
}

extension Action {
    /// A short description such as `mouseClick(middle)` or `openApp(com.apple.Terminal)`.
    public var summary: String {
        switch self {
        case .none: "none"
        case .mouseClick(let button, let count, let modifiers):
            "mouseClick(\(button.rawValue)\(count > 1 ? " ×\(count)" : "")\(Self.modifierSuffix(modifiers)))"
        case .keyShortcut(let keyCode, let modifiers, let display):
            "keyShortcut(\(display.isEmpty ? "key \(keyCode)\(Self.modifierSuffix(modifiers))" : display))"
        case .systemKey(let key, let fine): "systemKey(\(key.rawValue)\(fine ? ", fine" : ""))"
        case .adjust(let target, _, _): "adjust(\(target.rawValue))"
        case .stepped(let increase, let decrease): "stepped(\(increase.summary) / \(decrease.summary))"
        case .system(let command): "system(\(command.name))"
        case .openApp(let bundleID, let toggle): "openApp(\(bundleID)\(toggle ? ", toggle" : ""))"
        case .openURL(let url): "openURL(\(url.absoluteString))"
        case .openFile(let path, _): "openFile(\(path))"
        case .shortcut(let name): "shortcut(\(name))"
        case .appleScript: "appleScript"
        case .shell(let command, _, _): "shell(\(command.count > 40 ? command.prefix(39) + "…" : command))"
        case .window(let command): "window(\(command.rawValue))"
        case .sequence(let steps, _): "sequence(\(steps.count) steps)"
        case .unsupported: "\(typeName) (unsupported)"
        }
    }

    private static func modifierSuffix(_ modifiers: [Modifier]) -> String {
        modifiers.isEmpty ? "" : " " + modifiers.map(\.rawValue).joined(separator: "+")
    }

    /// Whether the action may take long (scripts), so it runs without blocking later gestures.
    public var isLongRunning: Bool {
        switch self {
        case .shell, .appleScript, .shortcut: true
        case .sequence(let steps, _): steps.contains(where: \.isLongRunning)
        default: false
        }
    }
}

extension Rule {
    /// The trigger, such as "3·tap, Whole Pad" or "2·swipe ↑, Left Edge".
    public func triggerSummary(zones: [Zone]) -> String {
        let zoneName = trigger.zoneID.flatMap { id in zones.first { $0.id == id }?.name } ?? "Whole Pad"
        return "\(trigger.fingers)·\(trigger.gesture.shortName), \(zoneName)"
    }

    /// A phrase such as "3-finger tap".
    public var gesturePhrase: String { "\(trigger.fingers)-finger \(trigger.gesture.phrase)" }
}
