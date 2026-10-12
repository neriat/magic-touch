import Darwin
import Synchronization

/// The time of the last key press, shared between the keyboard tap (writer) and the gesture
/// engine (reader) without locks or actor hops (docs/09 §5, "ignore after typing").
///
/// The time is seconds of `CLOCK_UPTIME_RAW` (the same base as
/// `ProcessInfo.systemUptime` and the engine's monotonic clock).
public final class KeyActivityCell: Sendable {
    private let bits = Atomic<UInt64>(0)

    /// Creates an empty cell.
    public init() {}

    /// The last key press (uptime seconds), or `nil` before the first one.
    public var lastKeyDown: Double? {
        let value = bits.load(ordering: .relaxed)
        return value == 0 ? nil : Double(bitPattern: value)
    }

    /// Records a key press at `uptime` seconds. O(1), safe to call from an event tap callback.
    public func record(_ uptime: Double) {
        bits.store(uptime.bitPattern, ordering: .relaxed)
    }

    /// Records a key press now.
    public func recordNow() {
        record(Self.uptimeNow())
    }

    /// The current `CLOCK_UPTIME_RAW` time in seconds. No allocation.
    public static func uptimeNow() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }
}
