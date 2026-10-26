import Synchronization

/// What the event tap should suppress right now (docs/04 §7).
///
/// Packed into one `UInt64` so the event-tap thread can read it with a single atomic load:
/// bit 0 `claimed`, bit 1 `suppressScroll`, bit 2 `suppressGestures`, bit 3 `suppressClicks`,
/// bit 4 `clickArmed`, bits 32–63 `sessionSerial`.
public struct ClaimState: Sendable, Hashable {
    /// A rule owns the current (or just-ended) session.
    public var claimed: Bool
    /// Swallow scroll events.
    public var suppressScroll: Bool
    /// Swallow system gesture events (swipe, magnify, rotate).
    public var suppressGestures: Bool
    /// Swallow the tap-to-click mouse down/up pair.
    public var suppressClicks: Bool
    /// A click rule could use a press right now, so the event tap swallows the next physical
    /// press and its release (docs/04 §14).
    public var clickArmed: Bool = false
    /// The serial of the session the claim belongs to.
    public var sessionSerial: UInt32

    /// Nothing claimed.
    public static let none = ClaimState(
        claimed: false, suppressScroll: false, suppressGestures: false, suppressClicks: false, sessionSerial: 0)

    /// Creates a claim state.
    public init(
        claimed: Bool, suppressScroll: Bool, suppressGestures: Bool, suppressClicks: Bool, sessionSerial: UInt32
    ) {
        self.claimed = claimed
        self.suppressScroll = suppressScroll
        self.suppressGestures = suppressGestures
        self.suppressClicks = suppressClicks
        self.sessionSerial = sessionSerial
    }

    /// Unpacks a claim state.
    public init(packed: UInt64) {
        claimed = packed & 1 != 0
        suppressScroll = packed & 2 != 0
        suppressGestures = packed & 4 != 0
        suppressClicks = packed & 8 != 0
        clickArmed = packed & 16 != 0
        sessionSerial = UInt32(truncatingIfNeeded: packed >> 32)
    }

    /// The packed representation.
    public var packed: UInt64 {
        var bits: UInt64 = 0
        if claimed { bits |= 1 }
        if suppressScroll { bits |= 2 }
        if suppressGestures { bits |= 4 }
        if suppressClicks { bits |= 8 }
        if clickArmed { bits |= 16 }
        return bits | UInt64(sessionSerial) << 32
    }
}

/// An atomic ``ClaimState`` that any thread can read without locks (docs/02 §4).
public final class ClaimStateCell: Sendable {
    private let storage = Atomic<UInt64>(0)

    /// Creates a cell holding ``ClaimState/none``.
    public init() {}

    /// The current state.
    public func load() -> ClaimState {
        ClaimState(packed: storage.load(ordering: .acquiring))
    }

    /// The current state, packed (see ``ClaimState/packed``). One atomic load, no allocation:
    /// the event tap callback uses it.
    public func loadPacked() -> UInt64 {
        storage.load(ordering: .acquiring)
    }

    /// Replaces the state.
    public func store(_ state: ClaimState) {
        storage.store(state.packed, ordering: .releasing)
    }
}
