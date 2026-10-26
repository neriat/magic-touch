import Synchronization

/// The last physical press and release, shared between the event tap (writer) and the gesture
/// engine (reader) without locks or actor hops (docs/04 §14).
///
/// Times are seconds of `CLOCK_UPTIME_RAW`, like ``KeyActivityCell``. Each slot holds the time's
/// bit pattern with bit 0 replaced by the button (0 primary, 1 secondary); the reader compares
/// the slots with the values it saw last, so every new press and release is seen once.
public final class ButtonActivityCell: Sendable {
    private let down = Atomic<UInt64>(0)
    private let up = Atomic<UInt64>(0)

    /// Creates an empty cell.
    public init() {}

    /// Records a press or release at `uptime` seconds. O(1), no allocation: safe to call from an
    /// event tap callback.
    public func record(_ phase: ButtonEvent.Phase, button: ButtonEvent.Button, at uptime: Double) {
        let bits = (uptime.bitPattern & ~1) | (button == .secondary ? 1 : 0)
        switch phase {
        case .down: down.store(bits, ordering: .releasing)
        case .up: up.store(bits, ordering: .releasing)
        }
    }

    /// Records a press or release now.
    public func recordNow(_ phase: ButtonEvent.Phase, button: ButtonEvent.Button) {
        record(phase, button: button, at: KeyActivityCell.uptimeNow())
    }

    /// The raw slots, for ``ButtonActivityReader``.
    public var slots: (down: UInt64, up: UInt64) {
        (down.load(ordering: .acquiring), up.load(ordering: .acquiring))
    }

    /// Decodes a slot into its time (uptime seconds) and button, or `nil` for an empty slot.
    public static func decode(_ bits: UInt64) -> (time: Double, button: ButtonEvent.Button)? {
        guard bits != 0 else { return nil }
        return (Double(bitPattern: bits & ~1), bits & 1 == 1 ? .secondary : .primary)
    }
}

/// Reads new presses and releases from a ``ButtonActivityCell``. Owned by one reader (the
/// engine); starts at the cell's current state, so older presses are never replayed.
public struct ButtonActivityReader: Sendable {
    private let cell: ButtonActivityCell
    private var seenDown: UInt64
    private var seenUp: UInt64

    /// Creates a reader that ignores what the cell already holds.
    public init(cell: ButtonActivityCell) {
        self.cell = cell
        (seenDown, seenUp) = cell.slots
    }

    /// The presses and releases recorded since the last call, oldest first, with times in uptime
    /// seconds.
    public mutating func drain() -> [ButtonEvent] {
        let (down, up) = cell.slots
        var events: [ButtonEvent] = []
        if down != seenDown, let (time, button) = ButtonActivityCell.decode(down) {
            events.append(ButtonEvent(timestamp: time, phase: .down, button: button))
        }
        if up != seenUp, let (time, button) = ButtonActivityCell.decode(up) {
            events.append(ButtonEvent(timestamp: time, phase: .up, button: button))
        }
        seenDown = down
        seenUp = up
        if events.count == 2 && events[1].timestamp < events[0].timestamp { events.reverse() }
        return events
    }
}
