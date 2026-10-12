/// The lifecycle phase of one touch in one frame (docs/03 §3).
public enum TouchPhase: String, Sendable, Hashable, Codable, CaseIterable {
    /// The finger just touched down.
    case began
    /// The finger is down and moved since the previous frame.
    case moved
    /// The finger is down and did not move since the previous frame.
    case stationary
    /// The finger lifted. This is its last frame.
    case ended
    /// The finger is near the surface but not touching it. The engine ignores these.
    case hovering

    /// Whether the finger is in contact with the surface in this frame.
    public var isTouching: Bool {
        switch self {
        case .began, .moved, .stationary: true
        case .ended, .hovering: false
        }
    }
}

/// One contact on one device in one frame (docs/02 §5).
public struct TouchPoint: Sendable, Hashable, Codable {
    /// Stable per contact for its lifetime.
    public var id: Int32
    /// The lifecycle phase in this frame.
    public var phase: TouchPhase
    /// Normalized position 0…1 with the origin at the bottom-left (docs/03 §4).
    public var position: SIMD2<Float>
    /// Velocity in normalized units per second.
    public var velocity: SIMD2<Float>
    /// Contact size (arbitrary units, about 0…2).
    public var size: Float
    /// Ellipse angle in radians.
    public var angle: Float
    /// Ellipse major axis (millimetres on current hardware).
    public var majorAxis: Float
    /// Ellipse minor axis (millimetres on current hardware).
    public var minorAxis: Float
    /// Absolute position in millimetres, if available.
    public var positionMM: SIMD2<Float>

    /// Creates a touch point.
    public init(
        id: Int32,
        phase: TouchPhase,
        position: SIMD2<Float>,
        velocity: SIMD2<Float> = .zero,
        size: Float = 1,
        angle: Float = 0,
        majorAxis: Float = 0,
        minorAxis: Float = 0,
        positionMM: SIMD2<Float> = .zero
    ) {
        self.id = id
        self.phase = phase
        self.position = position
        self.velocity = velocity
        self.size = size
        self.angle = angle
        self.majorAxis = majorAxis
        self.minorAxis = minorAxis
        self.positionMM = positionMM
    }
}

/// One sample of all current touches on one device (docs/02 §5).
///
/// A frame with no touches is meaningful: MultitouchSupport sends one when the last finger
/// lifts, and the engine uses it to close sessions.
public struct TouchFrame: Sendable, Hashable, Codable {
    /// The device that produced the frame.
    public var deviceID: UInt64
    /// Seconds, monotonic, from the MultitouchSupport clock.
    public var timestamp: Double
    /// The device's frame counter.
    public var frameNumber: Int32
    /// The touches in this frame (at most 11 on current hardware).
    public var touches: [TouchPoint]

    /// Creates a frame.
    public init(deviceID: UInt64, timestamp: Double, frameNumber: Int32, touches: [TouchPoint]) {
        self.deviceID = deviceID
        self.timestamp = timestamp
        self.frameNumber = frameNumber
        self.touches = touches
    }

    /// The number of touches that are in contact with the surface (not hovering or ended).
    public var contactCount: Int {
        touches.reduce(0) { $0 + ($1.phase.isTouching ? 1 : 0) }
    }
}
