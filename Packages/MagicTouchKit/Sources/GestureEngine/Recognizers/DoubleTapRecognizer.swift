import ConfigModel
import Foundation

/// Double-tap (docs/04 §5.2): two tap sessions with the same fingers, the second starting
/// within `doubleTapInterval` of the first lift, and the second tap's centroid within 0.1 of
/// the first.
///
/// This is the only recognizer that spans two sessions. After a valid first tap it stays
/// `.possible` and exposes ``armedTap``; the engine keeps that record and hands it to the
/// double-tap recognizer of the next session on the same device.
struct DoubleTapRecognizer: Recognizer {
    /// The furthest the second tap may be from the first, in short-axis units.
    static let maxCentroidDistance: Float = 0.1

    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    /// The first tap, when this session may be the second.
    let firstTap: PendingTap?
    private(set) var state: RecognizerState = .possible
    /// Set at session end when this session was a valid first tap.
    private(set) var armedTap: PendingTap?

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds, firstTap: PendingTap?) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
        self.firstTap = firstTap
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: armedTap != nil || firstTap != nil ? 0.5 : 0
        default: 0
        }
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible, armedTap == nil else { return nil }
        if let failure = TapChecks.whileDown(session, now: now, thresholds: thresholds) {
            state = .failed(failure)
            return .failed(failure)
        }
        return nil
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible, armedTap == nil else { return nil }
        if let failure = TapChecks.atLift(session, now: now, thresholds: thresholds, fingers: fingers) {
            state = .failed(failure)
            return .failed(failure)
        }
        let centroid = TapChecks.tapCentroid(of: session)
        if let firstTap, session.startTime <= firstTap.deadline,
            length(centroid - firstTap.centroid) <= Self.maxCentroidDistance
        {
            state = .recognized
            return .recognized
        }
        // A valid first tap: wait for the second one.
        armedTap = PendingTap(
            ruleID: ruleID, deviceID: session.deviceID, sessionID: session.id, centroid: centroid, endTime: now,
            interval: thresholds.doubleTapInterval)
        return nil
    }
}
