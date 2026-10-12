import ConfigModel
import Foundation

/// Slide (docs/04 §5.2): a continuous movement along an axis that steps every `slideStep`.
///
/// - It **begins** once the movement along the axis reaches `slideActivation` and the axis is
///   dominant (at least 1.5× the other axis). It **fails** with `wrongMotion` if the other axis
///   dominates first, so lower candidates (a swipe along the other axis) can win.
/// - After it began, movement along the axis is accumulated from the start of the slide; each
///   time the accumulator passes ±step it emits `.step(±1)` (folded into one `.step(n)` per
///   update). The step count is therefore `floor(distance / slideStep)`. Up and right are +1,
///   unless `invert` is set. Movement along the other axis is ignored.
/// - With `slideAcceleration`, the step shrinks as the speed rises, down to half the step at
///   1 short-axis unit per second.
/// - At session end it emits `.ended`.
struct SlideRecognizer: Recognizer {
    /// The dominance ratio the axis needs to begin.
    static let axisRatio: Float = 1.5
    /// Positions are `Float`: a step that is short by less than this still counts.
    static let epsilon = 1e-4

    let ruleID: UUID
    let axis: Axis
    let invert: Bool
    let thresholds: Thresholds
    /// The session translation when the recognizer started.
    let startTranslation: SIMD2<Float>
    let claimsEarly: Bool
    private(set) var state: RecognizerState = .possible
    /// Movement along the axis that has not been turned into steps yet (signed).
    private var accumulator: Double = 0
    /// The axis position (relative to the start) at the previous update.
    private var lastAlong: Double = 0
    private var lastTime: Double?
    private var distance: Double = 0

    init(
        ruleID: UUID, axis: Axis, invert: Bool, thresholds: Thresholds, startTranslation: SIMD2<Float>,
        claimsEarly: Bool
    ) {
        self.ruleID = ruleID
        self.axis = axis
        self.invert = invert
        self.thresholds = thresholds
        self.startTranslation = startTranslation
        self.claimsEarly = claimsEarly
    }

    var progress: Double {
        switch state {
        case .began, .changed, .ended: 1
        case .possible: min(1, distance / max(thresholds.slideActivation, 1e-6))
        default: 0
        }
    }

    /// A slide keeps its claim while fingers lift (it ends when the session ends).
    var toleratesLift: Bool { state == .began || state == .changed }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        let translation = session.features.translation - startTranslation
        let along = Double(axis == .vertical ? translation.y : translation.x)
        let cross = Double(axis == .vertical ? translation.x : translation.y)
        switch state {
        case .possible:
            distance = abs(along)
            let activation = thresholds.slideActivation
            if abs(along) >= activation - 1e-9 && abs(along) >= Double(Self.axisRatio) * abs(cross) {
                state = .began
                accumulator = along
                lastAlong = along
                lastTime = now
                return .began
            }
            if abs(cross) >= activation && abs(cross) >= Double(Self.axisRatio) * abs(along) {
                let failure = FailReason.wrongMotion(
                    actual: axis == .vertical ? "horizontal" : "vertical", expected: axis.rawValue)
                state = .failed(failure)
                return .failed(failure)
            }
            return nil
        case .began, .changed:
            let delta = along - lastAlong
            let elapsed = lastTime.map { now - $0 } ?? 0
            lastAlong = along
            if delta != 0 { lastTime = now }
            accumulator += delta
            let step = stepSize(speed: elapsed > 0 ? abs(delta) / elapsed : 0)
            var steps = 0
            while accumulator >= step - Self.epsilon {
                accumulator -= step
                steps += 1
            }
            while accumulator <= -step + Self.epsilon {
                accumulator += step
                steps -= 1
            }
            guard steps != 0 else { return nil }
            state = .changed
            return .step(invert ? -steps : steps)
        default:
            return nil
        }
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        switch state {
        case .began, .changed:
            state = .ended
            return .ended
        case .possible:
            let failure = FailReason.tooShort(actual: distance, needed: thresholds.slideActivation, unit: .distance)
            state = .failed(failure)
            return .failed(failure)
        default:
            return nil
        }
    }

    /// The step size at `speed` (short-axis units per second).
    func stepSize(speed: Double) -> Double {
        let base = max(thresholds.slideStep, 1e-4)
        guard thresholds.slideAcceleration else { return base }
        // 1.0 at or below 0.2 units/s, falling linearly to 0.5 at 1.0 units/s.
        let factor = 1 - 0.5 * min(1, max(0, (speed - 0.2) / 0.8))
        return base * factor
    }
}
