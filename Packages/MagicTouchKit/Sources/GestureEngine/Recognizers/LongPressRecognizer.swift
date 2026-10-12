import ConfigModel
import Foundation

/// Long-press (docs/04 §5.2): the fingers stay down and still (at most `tapMaxMovement`) for
/// `longPressDuration`. It fires once, or, with a repeat interval, keeps firing while held.
struct LongPressRecognizer: Recognizer {
    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    let repeatInterval: Double?
    /// When the finger count settled; the hold is timed from here.
    let startTime: Double
    private(set) var state: RecognizerState = .possible
    private(set) var fireCount = 0
    private var nextRepeat: Double?
    private var lastNow: Double

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds, repeatInterval: Double?, startTime: Double) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
        self.repeatInterval = repeatInterval.flatMap { $0 > 0 ? $0 : nil }
        self.startTime = startTime
        self.lastNow = startTime
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: min(1, max(0, (lastNow - startTime) / thresholds.longPressDuration))
        default: 0
        }
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { state == .recognized }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        lastNow = now
        let moved = Double(session.features.maxDisplacement)
        switch state {
        case .possible:
            if moved > thresholds.tapMaxMovement {
                let failure = FailReason.movedTooMuch(actual: moved, limit: thresholds.tapMaxMovement)
                state = .failed(failure)
                return .failed(failure)
            }
            guard now - startTime >= thresholds.longPressDuration - 1e-6, session.contactCount == fingers else {
                return nil
            }
            state = .recognized
            fireCount = 1
            nextRepeat = repeatInterval.map { now + $0 }
            return .recognized
        case .recognized:
            // Repeat while the fingers stay down and still.
            guard let interval = repeatInterval, let due = nextRepeat, now >= due - 1e-6,
                session.contactCount == fingers, moved <= thresholds.tapMaxMovement
            else { return nil }
            fireCount += 1
            nextRepeat = due + interval
            return .recognized
        default:
            return nil
        }
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        let failure = FailReason.tooShort(
            actual: now - startTime, needed: thresholds.longPressDuration, unit: .seconds)
        state = .failed(failure)
        return .failed(failure)
    }
}
