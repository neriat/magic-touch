import ConfigModel
import Foundation

/// Rotate (docs/04 §5.2): the accumulated rotation (`SessionFeatures.rotation`, degrees,
/// counter-clockwise positive) reaches `rotateMinAngleDeg` in the configured direction. See
/// ``MagnitudeTracker`` for the discrete and continuous rules.
struct RotateRecognizer: Recognizer {
    let ruleID: UUID
    let direction: RotateDirection
    let claimsEarly: Bool
    /// The session rotation when the recognizer started.
    let startRotation: Float
    /// The session scale when the recognizer started.
    let startScale: Float
    let pinchMinScale: Double
    private var tracker: MagnitudeTracker

    init(
        ruleID: UUID, direction: RotateDirection, continuous: Bool, thresholds: Thresholds, startRotation: Float,
        startScale: Float, startTranslation: SIMD2<Float>, claimsEarly: Bool
    ) {
        self.ruleID = ruleID
        self.direction = direction
        self.claimsEarly = claimsEarly
        self.startRotation = startRotation
        self.startScale = startScale > 0 ? startScale : 1
        pinchMinScale = thresholds.pinchMinScale
        let names =
            direction == .clockwise
            ? (expected: "rotate cw", opposite: "rotate ccw") : ("rotate ccw", "rotate cw")
        tracker = MagnitudeTracker(
            threshold: thresholds.rotateMinAngleDeg, continuous: continuous,
            swipeMinDistance: thresholds.swipeMinDistance, startTranslation: startTranslation, names: names,
            unit: .degrees)
    }

    var state: RecognizerState { tracker.state }
    var progress: Double { tracker.progress }
    var toleratesLift: Bool { tracker.toleratesLift }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard session.contactCount >= 2 || tracker.toleratesLift else { return nil }
        let turned = Double(session.features.rotation - startRotation)
        let pinched = abs(Double(session.features.scale / startScale) - 1)
        return tracker.update(
            signed: direction == .counterClockwise ? turned : -turned, session: session,
            competing: (pinched / max(pinchMinScale, 1e-6), "pinch"))
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        tracker.sessionEnded()
    }
}
