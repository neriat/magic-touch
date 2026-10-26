import Foundation

/// One finger's track through a session (docs/04 §2).
///
/// Positions are normalized (0…1, origin bottom-left). Distances are in short-axis units.
public struct ContactTrack: Sendable, Hashable {
    /// The contact ID.
    public let id: Int32
    /// When it landed.
    public let startTime: Double
    /// Where it landed.
    public let startPosition: SIMD2<Float>
    /// The zones that contain the start position (bit = zone index).
    let startZoneMask: UInt64
    /// The latest position.
    public var position: SIMD2<Float>
    /// The latest velocity, normalized units per second.
    public var velocity: SIMD2<Float>
    /// The distance travelled.
    public var pathLength: Float
    /// The largest contact size seen.
    public var maxSize: Float
    /// When it lifted, if it did.
    public var endTime: Double?
    /// Whether it is a palm.
    public var isPalm: Bool
}

/// Features computed incrementally on every frame, in O(fingers) (docs/04 §2).
public struct SessionFeatures: Sendable, Hashable {
    /// The mean position of the counted contacts, normalized.
    public var centroid: SIMD2<Float> = .zero
    /// The centroid when the session started, normalized.
    public var startCentroid: SIMD2<Float> = .zero
    /// The centroid movement since the session started, in short-axis units. It is accumulated
    /// across finger-count changes, so a landing or lifting finger does not make it jump.
    public var translation: SIMD2<Float> = .zero
    /// Seconds since the first finger landed.
    public var duration: Double = 0
    /// The mean distance of the contacts from the centroid, in short-axis units.
    public var spread: Float = 0
    /// The spread when the count last changed.
    public var startSpread: Float = 0
    /// Accumulated rotation in degrees, counter-clockwise positive: the mean angle change of the
    /// contacts around the centroid, unwrapped, accumulated across finger-count changes.
    public var rotation: Float = 0
    /// Accumulated spread ratio (`spread / startSpread`), carried across finger-count changes
    /// (1 while fewer than two fingers are down). Used for pinch.
    public var scale: Float = 1
    /// The largest displacement of any contact from where it landed, in short-axis units.
    public var maxDisplacement: Float = 0
    /// Zones that contain the start position of every contact present at the last settle.
    public var startZoneHits: UInt64 = 0
    /// Zones that contain every current contact.
    public var currentZoneHits: UInt64 = 0
    /// Zones that contained the centroid at the last settle.
    public var centroidZoneHits: UInt64 = 0
}

/// One physical press of the pad during a session (docs/04 §14).
public struct Press: Sendable, Hashable {
    /// When the pad was pressed.
    public let downTime: Double
    /// When it was released, or `nil` while it is held.
    public var upTime: Double?
    /// The number of counted contacts at the press.
    public let fingers: Int
    /// The centroid of the contacts at the press, in short-axis units.
    public let centroid: SIMD2<Float>
    /// The largest distance a contact moved from where it was at the press, in short-axis units.
    public var movement: Float = 0
    /// Where each contact was at the press, normalized.
    let startPositions: [Int32: SIMD2<Float>]

    /// Whether the pad is still pressed.
    public var isHeld: Bool { upTime == nil }
}

/// Everything from the first counted finger down to the last one up on one device (docs/04 §2).
public struct Session: Sendable {
    /// The session ID.
    public let id: UUID
    /// The serial published in ``ClaimState``.
    public let serial: UInt32
    /// The device.
    public let deviceID: UInt64
    /// When the first finger landed.
    public let startTime: Double
    /// The counted contacts (not palms, hovers or edge-ignored contacts), by touch ID.
    public var contacts: [Int32: ContactTrack] = [:]
    /// The settled finger count (docs/04 §3), or 0 before the first settle.
    public var fingerCount = 0
    /// The highest simultaneous count of counted contacts.
    public var maxFingerCount = 0
    /// Every settled count, with the time it was first reached.
    public var countHistory: [(t: Double, count: Int)] = []
    /// The features.
    public var features = SessionFeatures()
    /// The rule that claimed the session.
    public var claimedBy: UUID?
    /// Whether the session is ignored ("ignore after typing").
    public var ignored = false
    /// The physical presses so far, oldest first (docs/04 §14).
    public var presses: [Press] = []

    /// The contacts currently down.
    var activeIDs: [Int32] = []
    /// The count that is waiting to settle, and since when.
    var pendingCount = 0
    var pendingSince: Double
    /// When the current settled count was first reached.
    var settledSince: Double
    /// The time of the latest frame.
    var lastFrameTime: Double
    /// The device's short-axis scale.
    let scale: SIMD2<Float>

    /// Translation bookkeeping: the accumulated translation and the centroid it is relative to.
    var translationBase: SIMD2<Float> = .zero
    var centroidBase: SIMD2<Float> = .zero
    /// Pinch bookkeeping: the accumulated scale when the contacts last changed.
    var scaleBase: Float = 1
    /// The accumulated rotation when the contacts last changed.
    var rotationBase: Float = 0
    /// Rotation bookkeeping: each contact's angle around the centroid in the previous frame.
    var lastAngles: [Int32: Float] = [:]

    init(id: UUID, serial: UInt32, deviceID: UInt64, startTime: Double, scale: SIMD2<Float>) {
        self.id = id
        self.serial = serial
        self.deviceID = deviceID
        self.startTime = startTime
        self.pendingSince = startTime
        self.settledSince = startTime
        self.lastFrameTime = startTime
        self.scale = scale
    }

    /// The number of counted contacts currently down.
    public var contactCount: Int { activeIDs.count }

    /// Whether the pad is pressed right now.
    public var isPressed: Bool { presses.last?.isHeld ?? false }

    /// The start-centroid in short-axis units.
    var startCentroidScaled: SIMD2<Float> { features.startCentroid * scale }

    /// Zones that contain the start position of every counted contact in the session, including
    /// ones that already lifted. Used for tap-family candidates.
    var allContactsStartZoneMask: UInt64 {
        contacts.values.reduce(UInt64.max) { $0 & $1.startZoneMask }
    }
}
