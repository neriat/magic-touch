/// The engine's claim as the event tap sees it (docs/04 §7).
///
/// The same bit layout as `GestureEngine.ClaimState.packed` (bit 0 claimed, 1 scroll, 2 gestures,
/// 3 clicks, 4 click armed, bits 32–63 the session serial), so the tap reads one `UInt64` without
/// depending on the engine module.
public struct SuppressionClaim: Sendable, Hashable {
    /// A rule owns the current (or just-ended) session.
    public var claimed: Bool
    /// Swallow scroll events.
    public var scroll: Bool
    /// Swallow system gesture events.
    public var gestures: Bool
    /// Swallow tap-to-click mouse down/up pairs.
    public var clicks: Bool
    /// A click rule could use a physical press: swallow the next left or right down and its up
    /// (docs/04 §14).
    public var clickArmed: Bool

    /// Nothing claimed.
    public static let none = SuppressionClaim(claimed: false, scroll: false, gestures: false, clicks: false)

    /// Creates a claim.
    public init(claimed: Bool, scroll: Bool, gestures: Bool, clicks: Bool, clickArmed: Bool = false) {
        self.claimed = claimed
        self.scroll = scroll
        self.gestures = gestures
        self.clicks = clicks
        self.clickArmed = clickArmed
    }

    /// Unpacks `ClaimState.packed`.
    public init(packed: UInt64) {
        claimed = packed & 1 != 0
        scroll = packed & 2 != 0
        gestures = packed & 4 != 0
        clicks = packed & 8 != 0
        clickArmed = packed & 16 != 0
    }
}

/// An input event, reduced to what the suppression decision needs (no `CGEvent`, so it is
/// testable and costs nothing to build).
public struct TapEvent: Sendable, Hashable {
    /// What kind of event it is.
    public enum Kind: Sendable, Hashable {
        /// `scrollWheel`.
        case scroll
        /// The raw gesture-family types 29, 30, 31, 18, 19, 32 and 34.
        case gesture
        /// Type 20, the end of a gesture.
        case gestureEnd
        /// A mouse button press; `button` 0 left, 1 right, 2 other.
        case mouseDown(button: Int)
        /// A mouse button release.
        case mouseUp(button: Int)
        /// Anything else.
        case other
    }

    /// What kind of event it is.
    public var kind: Kind
    /// Whether it carries `MagicTouchMarker` (Magic Touch posted it).
    public var marked: Bool
    /// `kCGScrollWheelEventScrollPhase` (1 began, 2 changed, 4 ended, 8 cancelled, 128 may begin).
    public var scrollPhase: Int64
    /// `kCGScrollWheelEventMomentumPhase` (1 begin, 2 continue, 3 end).
    public var momentumPhase: Int64

    /// Creates an event.
    public init(kind: Kind, marked: Bool = false, scrollPhase: Int64 = 0, momentumPhase: Int64 = 0) {
        self.kind = kind
        self.marked = marked
        self.scrollPhase = scrollPhase
        self.momentumPhase = momentumPhase
    }

    /// Whether the event shows a finger on a trackpad (docs/03 §5): an unmarked scroll that has a
    /// scroll phase (mouse wheels have none; momentum comes after the fingers lifted) or a
    /// gesture-family event.
    public var isTrackpadActivity: Bool {
        guard !marked else { return false }
        switch kind {
        case .scroll: return scrollPhase != 0 && momentumPhase == 0
        case .gesture, .gestureEnd: return true
        default: return false
        }
    }

    /// The kind of a raw `CGEventType` value.
    public static func kind(rawType: UInt32) -> Kind {
        switch rawType {
        case 22: .scroll
        case 29, 30, 31, 18, 19, 32, 34: .gesture
        case 20: .gestureEnd
        case 1: .mouseDown(button: 0)
        case 2: .mouseUp(button: 0)
        case 3: .mouseDown(button: 1)
        case 4: .mouseUp(button: 1)
        case 25: .mouseDown(button: 2)
        case 26: .mouseUp(button: 2)
        default: .other
        }
    }
}

/// The suppression decision of the event tap (docs/09 §3), as a pure value type: the tap
/// thread owns one and calls ``decide(_:claim:)`` for every event. O(1), no allocation.
///
/// - Events carrying the marker always pass.
/// - **Scroll:** swallowed while the claim suppresses scrolling; the scroll sequence is then
///   remembered, so its momentum events are swallowed after the claim clears, until the
///   momentum ends or a new sequence begins. Scroll events of the same sequence that passed
///   before the claim started count as **leaked**. When the app already saw the sequence begin,
///   its ended/cancelled event passes, so the app can close the sequence.
/// - **Gestures** (magnify, rotate, swipe, smart magnify, pressure, begin): swallowed while the
///   claim suppresses gestures; an end-gesture event is swallowed only if its begin was.
/// - **Clicks:** a mouse down is swallowed while the claim suppresses clicks, and a left or right
///   down while a click rule is armed (a physical press for a click gesture, docs/04 §14); its up
///   is swallowed only if the down was, so a button never stays stuck.
public struct SuppressionPolicy: Sendable {
    /// What happened to an event.
    public enum Outcome: Sendable, Hashable {
        /// Delivered.
        case pass
        /// Dropped.
        case swallow(Category)
    }

    /// Why an event was dropped (for the counters).
    public enum Category: Sendable, Hashable {
        case scroll, momentum, gesture, click
    }

    /// The current scroll sequence is being swallowed (momentum included).
    public private(set) var swallowingSequence = false
    /// Scroll events of the current sequence that passed (not yet counted as leaked).
    public private(set) var passedInSequence = 0
    /// Whether an app saw the current sequence begin.
    private var appSawSequence = false
    private var swallowedGestureBegin = false
    private var swallowedDown = (false, false, false)

    /// Creates the policy.
    public init() {}

    /// Decides one event. `leaked` is increased by the scroll events that passed before a claim
    /// started swallowing their sequence.
    public mutating func decide(_ event: TapEvent, claim: SuppressionClaim, leaked: inout Int) -> Outcome {
        guard !event.marked else { return .pass }
        switch event.kind {
        case .scroll: return scroll(event, claim: claim, leaked: &leaked)
        case .gesture, .gestureEnd: return gesture(end: event.kind == .gestureEnd, claim: claim)
        case .mouseDown(let button): return click(button: button, down: true, claim: claim)
        case .mouseUp(let button): return click(button: button, down: false, claim: claim)
        case .other: return .pass
        }
    }

    private mutating func gesture(end: Bool, claim: SuppressionClaim) -> Outcome {
        if end {
            guard swallowedGestureBegin || claim.gestures else { return .pass }
            swallowedGestureBegin = false
            return .swallow(.gesture)
        }
        guard claim.gestures else { return .pass }
        swallowedGestureBegin = true
        return .swallow(.gesture)
    }

    private mutating func click(button: Int, down: Bool, claim: SuppressionClaim) -> Outcome {
        if down {
            guard claim.clicks || (claim.clickArmed && button < 2) else { return .pass }
            setDown(button, true)
            return .swallow(.click)
        }
        guard isDown(button) else { return .pass }
        setDown(button, false)
        return .swallow(.click)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private mutating func scroll(_ event: TapEvent, claim: SuppressionClaim, leaked: inout Int) -> Outcome {
        let phase = event.scrollPhase
        let momentum = event.momentumPhase
        if phase == 1 || phase == 128 {
            // A new sequence starts: forget the old one.
            swallowingSequence = false
            passedInSequence = 0
            appSawSequence = false
        }
        if claim.scroll {
            if !swallowingSequence {
                leaked += passedInSequence
                passedInSequence = 0
                swallowingSequence = true
            }
            if appSawSequence && (phase == 4 || phase == 8) { return .pass }
            return .swallow(momentum != 0 ? .momentum : .scroll)
        }
        if swallowingSequence {
            if momentum != 0 {
                if momentum == 3 { swallowingSequence = false }
                return .swallow(.momentum)
            }
            if phase == 2 { return .swallow(.scroll) }  // the tail of a claimed sequence
            if phase == 4 || phase == 8 {
                swallowingSequence = false
                return appSawSequence ? .pass : .swallow(.scroll)
            }
        }
        if phase != 0 && momentum == 0 {
            passedInSequence += 1
            appSawSequence = true
        }
        if phase == 4 || phase == 8 { passedInSequence = 0 }
        return .pass
    }

    private func isDown(_ button: Int) -> Bool {
        switch button {
        case 0: swallowedDown.0
        case 1: swallowedDown.1
        default: swallowedDown.2
        }
    }

    private mutating func setDown(_ button: Int, _ value: Bool) {
        switch button {
        case 0: swallowedDown.0 = value
        case 1: swallowedDown.1 = value
        default: swallowedDown.2 = value
        }
    }
}
