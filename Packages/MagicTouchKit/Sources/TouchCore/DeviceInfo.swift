/// A multitouch device as shown to the rest of the app (docs/03 §5).
public struct DeviceInfo: Sendable, Identifiable, Hashable {
    /// The MultitouchSupport device ID (stable across reconnects).
    public let id: UInt64
    /// A display name, such as "Built-in Trackpad" or "Magic Trackpad".
    public var name: String
    /// Whether this is the laptop's built-in trackpad.
    public var isBuiltIn: Bool
    /// The surface size in millimetres (width, height), if the device reports it.
    public var surfaceSizeMM: SIMD2<Float>?
    /// Whether the device is started and delivering frames.
    public var isRunning: Bool
    /// The measured frame rate, for Settings ▸ Devices.
    public var framesPerSecond: Double
    /// Whether the user enabled the device.
    public var enabled: Bool

    /// Creates a device description.
    public init(
        id: UInt64,
        name: String,
        isBuiltIn: Bool,
        surfaceSizeMM: SIMD2<Float>?,
        isRunning: Bool = false,
        framesPerSecond: Double = 0,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.surfaceSizeMM = surfaceSizeMM
        self.isRunning = isRunning
        self.framesPerSecond = framesPerSecond
        self.enabled = enabled
    }

    /// The fallback aspect ratio (width / height) when the surface size is unknown.
    public static let fallbackAspectRatio: Float = 16.0 / 10.0

    /// Width divided by height of the touch surface, or 16:10 when unknown.
    public var aspectRatio: Float {
        guard let size = surfaceSizeMM, size.x > 0, size.y > 0 else { return Self.fallbackAspectRatio }
        return size.x / size.y
    }

    /// `min(w, h) / max(w, h)` of the surface. Converts normalized distances to units of the
    /// shorter axis (docs/03 §4).
    public var minorAxisScale: Float {
        let ratio = aspectRatio
        return ratio >= 1 ? 1 / ratio : ratio
    }
}

/// The distance between two normalized positions, in **normalized units of the shorter axis**
/// (docs/03 §4).
///
/// Normalized coordinates stretch each axis to 0…1, so one unit of x is longer than one unit
/// of y on a wide trackpad. This helper rescales both axes to millimetre proportions and
/// divides by the shorter side, so a threshold such as "3%" means the same physical
/// fraction on every trackpad size.
///
/// - Parameters:
///   - first: A normalized position (0…1, origin bottom-left).
///   - second: Another normalized position.
///   - aspectRatio: The device's width / height (`DeviceInfo.aspectRatio`).
/// - Returns: The distance, where 1.0 equals the length of the shorter axis.
public func distanceNorm(_ first: SIMD2<Float>, _ second: SIMD2<Float>, aspectRatio: Float) -> Float {
    let ratio = aspectRatio > 0 ? aspectRatio : DeviceInfo.fallbackAspectRatio
    var delta = second - first
    // Scale to proportions where the shorter axis has length 1.
    if ratio >= 1 {
        delta.x *= ratio
    } else {
        delta.y /= ratio
    }
    return (delta * delta).sum().squareRoot()
}

/// The distance between two normalized positions on `device`, in normalized units of the
/// shorter axis. See ``distanceNorm(_:_:aspectRatio:)``.
public func distanceNorm(_ first: SIMD2<Float>, _ second: SIMD2<Float>, device: DeviceInfo) -> Float {
    distanceNorm(first, second, aspectRatio: device.aspectRatio)
}
