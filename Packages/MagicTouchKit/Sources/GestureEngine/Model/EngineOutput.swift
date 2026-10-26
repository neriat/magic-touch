import ConfigModel
import Foundation

/// Everything the engine publishes (docs/02 §5).
public enum EngineOutput: Sendable {
    /// A rule fired (discrete) or stepped (continuous).
    case gesture(GestureEvent)
    /// The live session state, for `mtctl` and tests. At most one per frame.
    case snapshot(EngineSnapshot)
    /// Sessions, failures, claims and deferrals, for the event log.
    case diagnostic(EngineDiagnostic)
}

/// A recognized gesture (docs/02 §5).
public struct GestureEvent: Sendable, Hashable {
    /// What happened.
    public enum Kind: Sendable, Hashable {
        /// A discrete gesture fired (a long-press with repeat fires several times).
        case discrete
        /// A continuous gesture began.
        case continuousBegan
        /// A continuous gesture stepped by the given amount.
        case continuousStep(Int)
        /// A continuous gesture ended.
        case continuousEnded
    }

    /// The rule that fired.
    public var ruleID: UUID
    /// The rule's name, for logs.
    public var ruleName: String
    /// What happened.
    public var kind: Kind
    /// The session the gesture belongs to.
    public var sessionID: UUID
    /// The device the session ran on.
    public var deviceID: UInt64
    /// When it happened, in the frame timebase (seconds).
    public var timestamp: Double
    /// Recognized but not to be executed (global or per-rule dry run).
    public var dryRun: Bool

    /// Creates an event.
    public init(
        ruleID: UUID, ruleName: String, kind: Kind, sessionID: UUID, deviceID: UInt64, timestamp: Double, dryRun: Bool
    ) {
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.kind = kind
        self.sessionID = sessionID
        self.deviceID = deviceID
        self.timestamp = timestamp
        self.dryRun = dryRun
    }

    /// A short description such as "Middle Click" or "Volume Strip step +1".
    public var summary: String {
        switch kind {
        case .discrete: ruleName
        case .continuousBegan: "\(ruleName) began"
        case .continuousStep(let step): "\(ruleName) step \(step > 0 ? "+" : "")\(step)"
        case .continuousEnded: "\(ruleName) ended"
        }
    }
}

/// A diagnostic for the event log (docs/08 §7).
public struct EngineDiagnostic: Sendable, Hashable {
    /// What happened.
    public enum Kind: Sendable, Hashable {
        /// A session started.
        case sessionBegan
        /// A session ended. `timedOut` is true when no frame arrived for 250 ms.
        case sessionEnded(fingers: Int, duration: Double, timedOut: Bool)
        /// A candidate failed.
        case candidateFailed(ruleID: UUID, ruleName: String, reason: FailReason)
        /// A rule claimed the session. `early` is true for a claim before recognition.
        case claimed(ruleID: UUID, ruleName: String, early: Bool)
        /// A recognized tap waits for a possible double-tap until `until`.
        case deferred(ruleID: UUID, ruleName: String, until: Double)
        /// A deferred tap was dropped because the double-tap fired.
        case deferralCancelled(ruleID: UUID, ruleName: String)
        /// The pad was pressed (a physical click) with `fingers` counted contacts (docs/04 §14).
        case pressed(fingers: Int)
        /// The press ended after `held` seconds.
        case released(held: Double)
    }

    /// What happened.
    public var kind: Kind
    /// The session, if any.
    public var sessionID: UUID?
    /// The device.
    public var deviceID: UInt64
    /// When it happened, in the frame timebase (seconds).
    public var timestamp: Double

    /// Creates a diagnostic.
    public init(kind: Kind, sessionID: UUID?, deviceID: UInt64, timestamp: Double) {
        self.kind = kind
        self.sessionID = sessionID
        self.deviceID = deviceID
        self.timestamp = timestamp
    }
}

/// The live state of one device's session, for the recognizer panel (docs/08 §3).
public struct EngineSnapshot: Sendable {
    /// The device.
    public var deviceID: UInt64
    /// The session, or `nil` when the pad is idle.
    public var sessionID: UUID?
    /// When the snapshot was taken (frame timebase).
    public var timestamp: Double
    /// Whether fingers are still down.
    public var isActive: Bool
    /// The settled finger count (0 before the first settle).
    public var fingerCount: Int
    /// The highest simultaneous finger count so far.
    public var maxFingerCount: Int
    /// The current number of counted (non-palm) contacts.
    public var contactCount: Int
    /// The current centroid, normalized.
    public var centroid: SIMD2<Float>
    /// The centroid at session start, normalized.
    public var startCentroid: SIMD2<Float>
    /// The accumulated centroid movement, in short-axis units.
    public var translation: SIMD2<Float>
    /// The accumulated spread ratio (`spread / startSpread` across finger-count changes).
    public var spreadRatio: Float
    /// Accumulated rotation in degrees, counter-clockwise positive.
    public var rotation: Float
    /// Seconds since the first finger landed.
    public var duration: Double
    /// The zones every contact started in.
    public var startZoneIDs: [UUID]
    /// The rule that claimed the session.
    public var claimedBy: UUID?
    /// The candidates, sorted by score (highest first).
    public var candidates: [CandidateSnapshot]
    /// The rules that were not candidates, and why.
    public var excluded: [ExcludedRule]
}

/// One candidate row of the recognizer panel.
public struct CandidateSnapshot: Sendable, Hashable, Identifiable {
    /// The rule ID.
    public var id: UUID
    /// The rule's name.
    public var ruleName: String
    /// The arbitration score (docs/04 §6.1).
    public var score: Int
    /// The recognizer state.
    public var state: RecognizerState
    /// Progress toward recognition, 0…1.
    public var progress: Double
    /// How many times it fired (repeats) or stepped.
    public var fireCount: Int
    /// Recognized, but waiting for a higher-scored candidate or a possible double-tap.
    public var isWaiting: Bool
}

/// One "not a candidate" row of the recognizer panel.
public struct ExcludedRule: Sendable, Hashable, Identifiable {
    /// The rule ID.
    public var id: UUID
    /// The rule's name.
    public var ruleName: String
    /// Why it was excluded.
    public var reason: ExclusionReason
}
