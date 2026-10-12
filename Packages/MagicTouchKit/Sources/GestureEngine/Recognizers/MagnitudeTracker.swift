import ConfigModel
import Foundation

/// The state machine shared by pinch and rotate (docs/04 §5.2): a signed magnitude (spread
/// change or rotation) that must reach a threshold in the configured direction.
///
/// - **Discrete:** recognized when `signed ≥ threshold`; fails with `wrongMotion` when
///   `signed ≤ -threshold` (the opposite direction).
/// - **Continuous:** begins when `|signed| ≥ threshold / 2` in either direction, then steps
///   every `threshold / 2`: the configured direction is +1, the opposite −1.
/// - Either way, a centroid translation of `swipeMinDistance` before recognition fails it
///   (`movedTooMuch`), so a swipe is not taken for a pinch or a rotation, and so does the other
///   magnitude gesture reaching its own threshold first (a pinch fails once the fingers turned
///   `rotateMinAngleDeg`, a rotation once the spread changed `pinchMinScale`), so the two never
///   wait on each other until the fingers lift.
struct MagnitudeTracker: Sendable {
    let threshold: Double
    let continuous: Bool
    let swipeMinDistance: Double
    let startTranslation: SIMD2<Float>
    /// The names of the configured and the opposite motion, for failure messages.
    let names: (expected: String, opposite: String)
    let unit: FailReason.Unit
    private(set) var state: RecognizerState = .possible
    private(set) var magnitude: Double = 0
    private var emitted = 0

    init(
        threshold: Double, continuous: Bool, swipeMinDistance: Double, startTranslation: SIMD2<Float>,
        names: (expected: String, opposite: String), unit: FailReason.Unit
    ) {
        self.threshold = max(threshold, 1e-6)
        self.continuous = continuous
        self.swipeMinDistance = swipeMinDistance
        self.startTranslation = startTranslation
        self.names = names
        self.unit = unit
    }

    var stepSize: Double { threshold / 2 }

    var progress: Double {
        switch state {
        case .possible: min(1, abs(magnitude) / (continuous ? stepSize : threshold))
        case .failed: 0
        default: 1
        }
    }

    var toleratesLift: Bool { state == .began || state == .changed }

    /// Advances with the signed magnitude (positive = the configured direction). `competing`
    /// is the other gesture's progress toward its own threshold (1 = reached) and its name.
    mutating func update(
        signed: Double, session: Session, competing: (progress: Double, name: String)
    ) -> RecognizerSignal? {
        magnitude = signed
        switch state {
        case .possible:
            let moved = Double(length(session.features.translation - startTranslation))
            if moved >= swipeMinDistance {
                return fail(.movedTooMuch(actual: moved, limit: swipeMinDistance))
            }
            if competing.progress >= 1 && abs(signed) < (continuous ? stepSize : threshold) {
                return fail(.wrongMotion(actual: competing.name, expected: names.expected))
            }
            if continuous {
                guard abs(signed) >= stepSize - 1e-9 else { return nil }
                state = .began
                return .began
            }
            if signed >= threshold - 1e-9 {
                state = .recognized
                return .recognized
            }
            if signed <= -threshold + 1e-9 {
                return fail(.wrongMotion(actual: names.opposite, expected: names.expected))
            }
            return nil
        case .began, .changed:
            let target = Int((signed / stepSize + (signed >= 0 ? 1e-4 : -1e-4)).rounded(.towardZero))
            guard target != emitted else { return nil }
            let step = target - emitted
            emitted = target
            state = .changed
            return .step(step)
        default:
            return nil
        }
    }

    mutating func sessionEnded() -> RecognizerSignal? {
        switch state {
        case .began, .changed:
            state = .ended
            return .ended
        case .possible:
            return fail(.tooShort(actual: abs(magnitude), needed: continuous ? stepSize : threshold, unit: unit))
        default:
            return nil
        }
    }

    private mutating func fail(_ reason: FailReason) -> RecognizerSignal {
        state = .failed(reason)
        return .failed(reason)
    }
}
