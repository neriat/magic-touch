import ConfigModel
import Foundation

/// Tap (docs/04 §5.2): every finger lands and lifts within `tapMaxDuration`, moving at most
/// `tapMaxMovement`. The finger count is the maximum simultaneous count.
struct TapRecognizer: Recognizer {
    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    private(set) var state: RecognizerState = .possible

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
    }

    var progress: Double { state == .recognized ? 1 : 0 }
    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        if let failure = TapChecks.whileDown(session, now: now, thresholds: thresholds) {
            state = .failed(failure)
            return .failed(failure)
        }
        return nil
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        if let failure = TapChecks.atLift(session, now: now, thresholds: thresholds, fingers: fingers) {
            state = .failed(failure)
            return .failed(failure)
        }
        state = .recognized
        return .recognized
    }
}
