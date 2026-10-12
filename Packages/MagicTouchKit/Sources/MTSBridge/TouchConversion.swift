import CMultitouch
import TouchCore

/// Converts raw `MTTouch` contacts into ``TouchFrame``s, tracking which contacts are active
/// so it can assign phases (docs/03 §3). One converter per device.
public struct MTTouchConverter: Sendable {
    /// Movement (normalized units) above which a touching contact is `.moved`.
    public static let movementThreshold: Float = 0.0005

    /// Active contacts and the position at which each last reported `.began` or `.moved`.
    private var anchors: [Int32: SIMD2<Float>] = [:]
    /// The last position of each active contact, used to synthesize `.ended`.
    private var lastPoints: [Int32: TouchPoint] = [:]

    /// Creates a converter with no active contacts.
    public init() {}

    /// The IDs of the contacts currently touching.
    public var activeIDs: Set<Int32> { Set(anchors.keys) }

    /// Maps one MultitouchSupport state to a ``TouchPhase``.
    ///
    /// - Parameters:
    ///   - state: The raw `MTTouchState` value.
    ///   - wasActive: Whether the contact was touching in the previous frame.
    ///   - moved: Whether it moved more than ``movementThreshold``.
    /// - Returns: The phase, or nil to drop the contact from the frame.
    public static func phase(forState state: UInt32, wasActive: Bool, moved: Bool) -> TouchPhase? {
        switch state {
        case MTTouchStateMakeTouch.rawValue, MTTouchStateTouching.rawValue:
            // A Touching contact we never saw begin (for example, the device started
            // mid-touch) begins now, so every session sees `.began` first.
            guard wasActive else { return .began }
            return moved ? .moved : .stationary
        case MTTouchStateBreakTouch.rawValue:
            return wasActive ? .ended : nil
        case MTTouchStateStartInRange.rawValue, MTTouchStateHoverInRange.rawValue,
            MTTouchStateLingerInRange.rawValue:
            // A contact that goes from touching straight to hovering has lifted.
            return wasActive ? .ended : .hovering
        default:
            // NotTracking, OutOfRange and unknown states are dropped; an active contact ends.
            return wasActive ? .ended : nil
        }
    }

    private static func length(_ vector: SIMD2<Float>) -> Float {
        (vector * vector).sum().squareRoot()
    }

    /// Builds a ``TouchPoint`` from a raw contact.
    public static func touchPoint(from touch: MTTouch, phase: TouchPhase) -> TouchPoint {
        TouchPoint(
            id: touch.identifier,
            phase: phase,
            position: SIMD2(touch.normalized.position.x, touch.normalized.position.y),
            velocity: SIMD2(touch.normalized.velocity.x, touch.normalized.velocity.y),
            size: touch.size,
            angle: touch.angle,
            majorAxis: touch.majorAxis,
            minorAxis: touch.minorAxis,
            positionMM: SIMD2(touch.absolute.position.x, touch.absolute.position.y)
        )
    }

    /// Converts one callback's contacts into a frame and updates the active set.
    ///
    /// Active contacts missing from `touches` get a synthesized `.ended` at their last
    /// position. An empty input with no active contacts gives an empty frame, which is
    /// forwarded so the engine can close sessions.
    public mutating func convert(
        _ touches: UnsafeBufferPointer<MTTouch>,
        deviceID: UInt64,
        timestamp: Double,
        frameNumber: Int32
    ) -> TouchFrame {
        var points: [TouchPoint] = []
        points.reserveCapacity(touches.count + anchors.count)
        var seen = Set<Int32>()

        for touch in touches {
            let id = touch.identifier
            guard seen.insert(id).inserted else { continue }  // a duplicate ID would confuse sessions
            let position = SIMD2(touch.normalized.position.x, touch.normalized.position.y)
            let anchor = anchors[id]
            let moved = anchor.map { Self.length(position - $0) > Self.movementThreshold } ?? false
            guard let phase = Self.phase(forState: touch.state.rawValue, wasActive: anchor != nil, moved: moved)
            else { continue }

            var point = Self.touchPoint(from: touch, phase: phase)
            switch phase {
            case .began, .moved:
                anchors[id] = position
                lastPoints[id] = point
            case .stationary:
                lastPoints[id] = point
            case .ended:
                if anchor != nil, touch.state.rawValue != MTTouchStateBreakTouch.rawValue,
                    let last = lastPoints[id]
                {
                    // Lifted into hover or out of range: end where the finger last touched.
                    point.position = last.position
                    point.positionMM = last.positionMM
                }
                anchors[id] = nil
                lastPoints[id] = nil
            case .hovering:
                break
            }
            points.append(point)
        }

        for id in anchors.keys.sorted() where !seen.contains(id) {
            if var last = lastPoints[id] {
                last.phase = .ended
                last.velocity = .zero
                points.append(last)
            }
            anchors[id] = nil
            lastPoints[id] = nil
        }

        return TouchFrame(deviceID: deviceID, timestamp: timestamp, frameNumber: frameNumber, touches: points)
    }
}

/// Validates the reverse-engineered `MTTouch` layout against the first contacts received
/// (docs/03 §2).
///
/// If more than ``maxFailureRatio`` of the first ``sampleSize`` contacts look implausible,
/// the layout is wrong for this macOS version and the bridge disables itself.
public struct LayoutSanityChecker: Sendable {
    /// How many contacts to inspect.
    public static let sampleSize = 200
    /// The failure ratio above which the layout is rejected.
    public static let maxFailureRatio = 0.05
    /// Slack around 0…1 for normalized positions. Real contacts at the very edge can read
    /// slightly outside the unit square.
    public static let positionTolerance: Float = 0.05

    /// The outcome so far.
    public enum Verdict: Sendable, Equatable {
        /// Fewer than ``sampleSize`` contacts inspected.
        case checking
        /// The layout looks right.
        case passed
        /// The layout is not recognized.
        case failed
    }

    /// The outcome so far.
    public private(set) var verdict = Verdict.checking
    /// Contacts inspected.
    public private(set) var inspected = 0
    /// Contacts that failed a check.
    public private(set) var failures = 0
    private var lastTimestamp: Double?

    /// Creates a checker.
    public init() {}

    /// Whether a single contact looks plausible, ignoring timestamp order.
    public static func isPlausible(_ touch: MTTouch) -> Bool {
        let position = touch.normalized.position
        let range = -positionTolerance...(1 + positionTolerance)
        return touch.state.rawValue <= MTTouchStateOutOfRange.rawValue
            && touch.identifier >= 0
            && position.x.isFinite && position.y.isFinite
            && range.contains(position.x) && range.contains(position.y)
            && touch.timestamp.isFinite && touch.timestamp >= 0
    }

    /// Inspects the contacts of one frame. Does nothing once a verdict is reached.
    public mutating func inspect(_ touches: UnsafeBufferPointer<MTTouch>) {
        guard verdict == .checking else { return }
        for touch in touches {
            var ok = Self.isPlausible(touch)
            if let last = lastTimestamp, touch.timestamp < last { ok = false }
            if touch.timestamp.isFinite { lastTimestamp = max(lastTimestamp ?? touch.timestamp, touch.timestamp) }
            inspected += 1
            if !ok { failures += 1 }
            if inspected >= Self.sampleSize {
                verdict = Double(failures) / Double(inspected) > Self.maxFailureRatio ? .failed : .passed
                return
            }
        }
    }
}
