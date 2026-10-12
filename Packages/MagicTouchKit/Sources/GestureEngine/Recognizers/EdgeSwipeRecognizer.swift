import ConfigModel
import Foundation

/// Edge-swipe (docs/04 §5.2): every contact starts within `edgeWidth` of the chosen edge, and
/// the movement is then recognized like a swipe in the configured direction. The zone is
/// ignored.
///
/// The edge test runs when candidates are selected (``isAtEdge(_:edge:width:)``), so a session
/// that starts outside the band never makes this rule a candidate.
struct EdgeSwipeRecognizer: Recognizer {
    let edge: Edge
    private var swipe: SwipeRecognizer

    init(
        ruleID: UUID, edge: Edge, direction: Direction, thresholds: Thresholds, startTime: Double,
        startTranslation: SIMD2<Float>, claimsEarly: Bool
    ) {
        self.edge = edge
        swipe = SwipeRecognizer(
            ruleID: ruleID, direction: direction, thresholds: thresholds, startTime: startTime,
            startTranslation: startTranslation, claimsEarly: claimsEarly)
    }

    var ruleID: UUID { swipe.ruleID }
    var state: RecognizerState { swipe.state }
    var progress: Double { swipe.progress }
    var claimsEarly: Bool { swipe.claimsEarly }
    var toleratesLift: Bool { swipe.toleratesLift }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        swipe.update(session, now: now)
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        swipe.sessionEnded(session, now: now)
    }

    /// Whether every counted contact of `session` started within `width` (short-axis units) of
    /// `edge`.
    static func isAtEdge(_ session: Session, edge: Edge, width: Double) -> Bool {
        let ids = session.activeIDs.isEmpty ? Array(session.contacts.keys) : session.activeIDs
        guard !ids.isEmpty else { return false }
        let scale = session.scale
        let limit = Float(width) + 1e-6
        return ids.allSatisfy { id in
            guard let start = session.contacts[id]?.startPosition else { return false }
            switch edge {
            case .left: return start.x * scale.x <= limit
            case .right: return (1 - start.x) * scale.x <= limit
            case .bottom: return start.y * scale.y <= limit
            case .top: return (1 - start.y) * scale.y <= limit
            }
        }
    }
}
