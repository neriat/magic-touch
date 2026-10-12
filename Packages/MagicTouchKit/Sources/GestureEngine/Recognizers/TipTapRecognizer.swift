import ConfigModel
import Foundation

/// Tip-tap (docs/04 §5.2): `fingers − 1` anchor fingers rest, and one more finger taps to their
/// left or right.
///
/// - The rule is a candidate when the settled count equals the anchor count (one fewer than the
///   trigger's fingers); it survives the count going up by the tapping finger and back down.
/// - The tapping finger must land at least ``anchorStillTime`` after the last anchor finger,
///   lift within `tapMaxDuration`, and move at most `tapMaxMovement`. Its side is its start x
///   against the anchors' centroid (short-axis units).
/// - It is recognized as soon as the tapping finger lifts, and can repeat in the same session.
/// - An anchor that lifts or moves more than `tapMaxMovement` fails it (or, after it fired,
///   stops the repeats). A tapping finger that stays down too long fails it (`tooSlow`), and so
///   does a tap on the wrong side (`wrongMotion`), so other candidates can win.
struct TipTapRecognizer: Recognizer {
    /// How long the anchor must rest before the tap.
    static let anchorStillTime = 0.1

    let ruleID: UUID
    let side: Side
    let thresholds: Thresholds
    let anchorIDs: [Int32]
    /// When the last anchor finger landed.
    let anchorLanded: Double
    private(set) var state: RecognizerState = .possible
    private(set) var fireCount = 0
    /// Non-anchor contacts already judged.
    private var handled: Set<Int32> = []
    private var stopped = false
    private var tapperDown = false

    init(ruleID: UUID, side: Side, thresholds: Thresholds, session: Session) {
        self.ruleID = ruleID
        self.side = side
        self.thresholds = thresholds
        anchorIDs = session.activeIDs
        anchorLanded = anchorIDs.compactMap { session.contacts[$0]?.startTime }.max() ?? session.startTime
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: tapperDown ? 0.5 : 0
        default: 0
        }
    }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible || (state == .recognized && !stopped) else { return nil }
        if let failure = anchorFailure(session) { return stop(failure) }
        let scale = session.scale
        let anchorX = anchorCentroidX(session)
        tapperDown = false
        // Contacts in landing order, so repeated taps are judged in sequence.
        let candidates = session.contacts.values
            .filter { !anchorIDs.contains($0.id) && !handled.contains($0.id) }
            .sorted { ($0.startTime, $0.id) < ($1.startTime, $1.id) }
        for contact in candidates {
            if contact.startTime < anchorLanded + Self.anchorStillTime - 1e-6 {
                handled.insert(contact.id)  // landed with the anchor: not a tip-tap
                continue
            }
            guard let end = contact.endTime else {
                if now - contact.startTime > thresholds.tapMaxDuration + 1e-6 {
                    handled.insert(contact.id)
                    return stop(.tooSlow(actual: now - contact.startTime, limit: thresholds.tapMaxDuration))
                }
                tapperDown = true
                continue
            }
            handled.insert(contact.id)
            let duration = end - contact.startTime
            if duration > thresholds.tapMaxDuration + 1e-6 {
                return stop(.tooSlow(actual: duration, limit: thresholds.tapMaxDuration))
            }
            let moved = Double(length((contact.position - contact.startPosition) * scale))
            if moved > thresholds.tapMaxMovement {
                return stop(.movedTooMuch(actual: moved, limit: thresholds.tapMaxMovement))
            }
            let tapSide: Side = contact.startPosition.x * scale.x < anchorX ? .left : .right
            guard tapSide == side else {
                return stop(.wrongMotion(actual: "tip-tap \(tapSide.rawValue)", expected: "tip-tap \(side.rawValue)"))
            }
            state = .recognized
            fireCount += 1
            return .recognized
        }
        return nil
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        let failure = FailReason.interruptedByLift
        state = .failed(failure)
        return .failed(failure)
    }

    /// Fails a possible recognizer; after it fired, only stops the repeats.
    private mutating func stop(_ reason: FailReason) -> RecognizerSignal? {
        if state == .possible {
            state = .failed(reason)
            return .failed(reason)
        }
        if case .tooSlow = reason { return nil }  // a slow extra finger does not end the repeats
        if case .wrongMotion = reason { return nil }
        stopped = true
        return nil
    }

    private func anchorFailure(_ session: Session) -> FailReason? {
        for id in anchorIDs {
            guard let anchor = session.contacts[id], anchor.endTime == nil else { return .interruptedByLift }
            let moved = Double(length((anchor.position - anchor.startPosition) * session.scale))
            if moved > thresholds.tapMaxMovement {
                return .movedTooMuch(actual: moved, limit: thresholds.tapMaxMovement)
            }
        }
        return nil
    }

    private func anchorCentroidX(_ session: Session) -> Float {
        let xs = anchorIDs.compactMap { session.contacts[$0]?.startPosition.x }
        guard !xs.isEmpty else { return 0 }
        return xs.reduce(0, +) / Float(xs.count) * session.scale.x
    }
}
