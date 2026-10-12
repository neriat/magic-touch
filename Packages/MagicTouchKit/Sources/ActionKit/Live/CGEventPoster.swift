import AppKit
import ConfigModel
import CoreGraphics
import Synchronization

/// Posts ``SyntheticEvent``s as `CGEvent`s to the HID event tap (docs/05 §2.1–2.4).
///
/// Every event comes from a `.hidSystemState` source and carries ``MagicTouchMarker`` in
/// `eventSourceUserData`. Posting needs Accessibility; without it macOS drops the events.
public struct CGEventPoster: EventPoster {
    /// The system uptime (ns) of the last post, so a command-line tool can wait before exiting.
    private static let lastPost = Atomic<UInt64>(0)

    /// Creates a poster.
    public init() {}

    /// Waits until `delay` has passed since the last post. A process that exits right after
    /// posting can lose its events: media keys, for example, are dropped. `mtctl` calls this
    /// before it exits.
    public static func waitForDelivery(delay: Duration = .milliseconds(500)) async {
        let last = lastPost.load(ordering: .relaxed)
        guard last > 0 else { return }
        let elapsed = Duration.nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - last))
        if elapsed < delay { try? await Task.sleep(for: delay - elapsed) }
    }

    /// Posts `events` in order.
    public func post(_ events: [SyntheticEvent]) throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw ActionError("could not create an event source")
        }
        source.userData = MagicTouchMarker
        for event in events {
            guard let cgEvent = Self.makeEvent(event, source: source) else {
                throw ActionError("could not create \(event)")
            }
            cgEvent.setIntegerValueField(.eventSourceUserData, value: MagicTouchMarker)
            cgEvent.post(tap: .cghidEventTap)
        }
        Self.lastPost.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), ordering: .relaxed)
    }

    /// The `CGEvent` for a synthetic event.
    static func makeEvent(_ event: SyntheticEvent, source: CGEventSource) -> CGEvent? {
        switch event {
        case .mouse(let button, let down, let clickState, let modifiers):
            let location = CGEvent(source: nil)?.location ?? .zero
            let type: CGEventType
            let cgButton: CGMouseButton
            switch button {
            case .left:
                type = down ? .leftMouseDown : .leftMouseUp
                cgButton = .left
            case .right:
                type = down ? .rightMouseDown : .rightMouseUp
                cgButton = .right
            case .middle, .back, .forward:
                type = down ? .otherMouseDown : .otherMouseUp
                cgButton = CGMouseButton(rawValue: UInt32(SyntheticEvent.buttonNumber(button))) ?? .center
            }
            let cgEvent = CGEvent(
                mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: cgButton)
            cgEvent?.setIntegerValueField(.mouseEventButtonNumber, value: SyntheticEvent.buttonNumber(button))
            cgEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
            cgEvent?.flags = flags(modifiers)
            return cgEvent
        case .key(let keyCode, let down, let modifiers):
            let cgEvent = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
            var flags = flags(modifiers)
            // Real arrow, navigation and function keys carry these flags; symbolic hotkeys such as
            // "Move left a space" (⌃←) are registered with them.
            if isFunctionKey(keyCode) { flags.formUnion([.maskSecondaryFn]) }
            if (123...126).contains(keyCode) { flags.formUnion([.maskNumericPad, .maskSecondaryFn]) }
            cgEvent?.flags = flags
            return cgEvent
        case .systemKey(let key, let down, let fine):
            let nxKey = Int(SyntheticEvent.nxKeyType(key))
            var modifierFlags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            if fine { modifierFlags.formUnion([.option, .shift]) }
            let nsEvent = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: modifierFlags, timestamp: 0, windowNumber: 0,
                context: nil, subtype: 8, data1: (nxKey << 16) | ((down ? 0xA : 0xB) << 8), data2: -1)
            return nsEvent?.cgEvent
        case .scroll(let vertical, let horizontal):
            return CGEvent(
                scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: vertical, wheel2: horizontal,
                wheel3: 0)
        }
    }

    /// The `CGEventFlags` of a modifier list.
    public static func flags(_ modifiers: [Modifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .cmd: flags.insert(.maskCommand)
            case .opt: flags.insert(.maskAlternate)
            case .ctrl: flags.insert(.maskControl)
            case .shift: flags.insert(.maskShift)
            case .fn: flags.insert(.maskSecondaryFn)
            }
        }
        return flags
    }

    private static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        let functionKeys: Set<UInt16> = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90, 115, 119,
            116, 121, 117,
        ]
        return functionKeys.contains(keyCode)
    }
}
