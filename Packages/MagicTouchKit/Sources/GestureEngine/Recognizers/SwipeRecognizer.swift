import ConfigModel
import Foundation

/// Swipe (docs/04 §5.2): the centroid travels at least `swipeMinDistance` within
/// `swipeMaxDuration`, in the configured direction.
///
/// A cardinal direction is a 4-way swipe: the dominant axis must be at least
/// `swipeDirectionRatio` times the other. A diagonal direction is an 8-way swipe: the angle must
/// lie within ±22.5° of the diagonal.
struct SwipeRecognizer: Recognizer {
    let ruleID: UUID
    let direction: Direction
    let thresholds: Thresholds
    /// When the finger count settled; the swipe is timed from here.
    let startTime: Double
    /// The session translation when the recognizer started.
    let startTranslation: SIMD2<Float>
    let claimsEarly: Bool
    private(set) var state: RecognizerState = .possible
    /// `.onLift` only: the distance threshold was crossed in the right direction.
    private(set) var isArmed = false
    private var distance: Double = 0

    init(
        ruleID: UUID, direction: Direction, thresholds: Thresholds, startTime: Double,
        startTranslation: SIMD2<Float>, claimsEarly: Bool
    ) {
        self.ruleID = ruleID
        self.direction = direction
        self.thresholds = thresholds
        self.startTime = startTime
        self.startTranslation = startTranslation
        self.claimsEarly = claimsEarly
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: min(1, distance / thresholds.swipeMinDistance)
        default: 0
        }
    }

    var toleratesLift: Bool { isArmed }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        let translation = session.features.translation - startTranslation
        distance = Double(length(translation))
        guard !isArmed else { return nil }
        let elapsed = now - startTime
        if distance < thresholds.swipeMinDistance {
            guard elapsed > thresholds.swipeMaxDuration else { return nil }
            return fail(.tooSlow(actual: elapsed, limit: thresholds.swipeMaxDuration))
        }
        if elapsed > thresholds.swipeMaxDuration + 1e-6 {
            return fail(.tooSlow(actual: elapsed, limit: thresholds.swipeMaxDuration))
        }
        guard Self.matches(translation, direction, ratio: thresholds.swipeDirectionRatio) else {
            return fail(.wrongDirection(actual: Self.nearestDirection(translation), expected: direction))
        }
        if thresholds.swipeFireMode == .onLift {
            isArmed = true
            return nil
        }
        state = .recognized
        return .recognized
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        let translation = session.features.translation - startTranslation
        distance = Double(length(translation))
        guard isArmed else {
            return fail(.tooShort(actual: distance, needed: thresholds.swipeMinDistance, unit: .distance))
        }
        // `.onLift`: the swipe must still be valid, so moving back cancels it.
        if distance < thresholds.swipeMinDistance {
            return fail(.tooShort(actual: distance, needed: thresholds.swipeMinDistance, unit: .distance))
        }
        guard Self.matches(translation, direction, ratio: thresholds.swipeDirectionRatio) else {
            return fail(.wrongDirection(actual: Self.nearestDirection(translation), expected: direction))
        }
        state = .recognized
        return .recognized
    }

    private mutating func fail(_ reason: FailReason) -> RecognizerSignal {
        state = .failed(reason)
        return .failed(reason)
    }

    /// Whether a translation (short-axis units, y up) goes in `direction`.
    static func matches(_ translation: SIMD2<Float>, _ direction: Direction, ratio: Double) -> Bool {
        if direction.isDiagonal {
            let angle = Double(atan2(translation.y, translation.x)) * 180 / .pi
            var delta = abs(angle - direction.angleDegrees).truncatingRemainder(dividingBy: 360)
            if delta > 180 { delta = 360 - delta }
            return delta <= 22.5 + 1e-9
        }
        let x = Double(translation.x)
        let y = Double(translation.y)
        switch direction {
        case .up: return y > 0 && y >= ratio * abs(x)
        case .down: return y < 0 && -y >= ratio * abs(x)
        case .right: return x > 0 && x >= ratio * abs(y)
        case .left: return x < 0 && -x >= ratio * abs(y)
        default: return false
        }
    }

    /// The nearest of the eight directions, for failure messages.
    static func nearestDirection(_ translation: SIMD2<Float>) -> Direction {
        Direction.nearest(toDegrees: Double(atan2(translation.y, translation.x)) * 180 / .pi)
    }
}
