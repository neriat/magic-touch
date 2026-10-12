import ConfigModel
import Foundation

/// Pinch (docs/04 §5.2): the spread ratio (`SessionFeatures.scale`, measured while at least two
/// fingers are down) grows by `pinchMinScale` (out) or shrinks by it (in). See
/// ``MagnitudeTracker`` for the discrete and continuous rules.
struct PinchRecognizer: Recognizer {
    let ruleID: UUID
    let direction: PinchDirection
    let claimsEarly: Bool
    /// The session scale when the recognizer started.
    let startScale: Float
    /// The session rotation when the recognizer started.
    let startRotation: Float
    let rotateMinAngle: Double
    private var tracker: MagnitudeTracker

    init(
        ruleID: UUID, direction: PinchDirection, continuous: Bool, thresholds: Thresholds, startScale: Float,
        startRotation: Float, startTranslation: SIMD2<Float>, claimsEarly: Bool
    ) {
        self.ruleID = ruleID
        self.direction = direction
        self.claimsEarly = claimsEarly
        self.startScale = startScale > 0 ? startScale : 1
        self.startRotation = startRotation
        rotateMinAngle = thresholds.rotateMinAngleDeg
        let names =
            direction == .outward ? (expected: "pinch out", opposite: "pinch in") : ("pinch in", "pinch out")
        tracker = MagnitudeTracker(
            threshold: thresholds.pinchMinScale, continuous: continuous, swipeMinDistance: thresholds.swipeMinDistance,
            startTranslation: startTranslation, names: names, unit: .distance)
    }

    var state: RecognizerState { tracker.state }
    var progress: Double { tracker.progress }
    var toleratesLift: Bool { tracker.toleratesLift }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard session.contactCount >= 2 || tracker.toleratesLift else { return nil }
        let change = Double(session.features.scale / startScale) - 1
        let turned = abs(Double(session.features.rotation - startRotation))
        return tracker.update(
            signed: direction == .outward ? change : -change, session: session,
            competing: (turned / max(rotateMinAngle, 1e-6), "rotate"))
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        tracker.sessionEnded()
    }
}
