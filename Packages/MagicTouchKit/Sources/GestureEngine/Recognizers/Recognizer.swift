import ConfigModel
import Foundation

/// What a recognizer reports after an update (docs/04 §5).
public enum RecognizerSignal: Sendable, Hashable {
    /// A discrete gesture fired (again, for a repeating long-press).
    case recognized
    /// A continuous gesture began.
    case began
    /// A continuous gesture stepped.
    case step(Int)
    /// A continuous gesture ended.
    case ended
    /// The recognizer failed.
    case failed(FailReason)
}

/// A value-type state machine that evaluates one rule's trigger against a session (docs/04 §5).
///
/// One update returns at most one signal; a continuous recognizer folds several steps into
/// one `.step(n)`.
protocol Recognizer: Sendable {
    /// The rule this recognizer evaluates.
    var ruleID: UUID { get }
    /// The current state.
    var state: RecognizerState { get }
    /// Progress toward recognition, 0…1, for the Playground.
    var progress: Double { get }
    /// Whether it asks for suppression as soon as it is the top candidate after settling.
    var claimsEarly: Bool { get }
    /// Whether the settled count may drop (fingers lifting) without failing it.
    var toleratesLift: Bool { get }
    /// Advances with the latest session state.
    mutating func update(_ session: Session, now: Double) -> RecognizerSignal?
    /// The session ended at `now` (the time of the last frame).
    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal?
}

extension Recognizer {
    var toleratesLift: Bool { false }
}

/// A double-tap's first tap, kept between sessions (docs/04 §5.2).
struct PendingTap: Sendable, Hashable {
    /// The double-tap rule.
    let ruleID: UUID
    /// The device the first tap happened on.
    let deviceID: UInt64
    /// The first tap's session.
    let sessionID: UUID
    /// The mean start position of the first tap's contacts, in short-axis units.
    let centroid: SIMD2<Float>
    /// When the first tap lifted.
    let endTime: Double
    /// The double-tap interval of the rule.
    let interval: Double

    /// The second tap must start before this time.
    var deadline: Double { endTime + interval }
}

/// The checks shared by tap and double-tap.
enum TapChecks {
    /// Fails while the fingers are still down, if the tap moved or lasted too long.
    static func whileDown(_ session: Session, now: Double, thresholds: Thresholds) -> FailReason? {
        let moved = Double(session.features.maxDisplacement)
        if moved > thresholds.tapMaxMovement {
            return .movedTooMuch(actual: moved, limit: thresholds.tapMaxMovement)
        }
        let duration = now - session.startTime
        if duration > thresholds.tapMaxDuration + 1e-6 {
            return .tooSlow(actual: duration, limit: thresholds.tapMaxDuration)
        }
        return nil
    }

    /// Fails at lift, if the tap moved, lasted too long or had the wrong finger count.
    static func atLift(_ session: Session, now: Double, thresholds: Thresholds, fingers: Int) -> FailReason? {
        if let failure = whileDown(session, now: now, thresholds: thresholds) { return failure }
        if session.maxFingerCount != fingers {
            return .fingerCountChanged(from: fingers, to: session.maxFingerCount)
        }
        return nil
    }

    /// The mean start position of every contact in the session, in short-axis units.
    static func tapCentroid(of session: Session) -> SIMD2<Float> {
        guard !session.contacts.isEmpty else { return .zero }
        var sum = SIMD2<Float>.zero
        for contact in session.contacts.values { sum += contact.startPosition }
        return sum / Float(session.contacts.count) * session.scale
    }
}
