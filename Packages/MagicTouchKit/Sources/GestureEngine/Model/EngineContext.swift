import Foundation
import Synchronization
import TouchCore

/// The engine's view of the outside world (docs/04 §8, §10).
public struct EngineContext: Sendable, Hashable {
    /// The frontmost app's bundle ID.
    public var frontmostBundleID: String?
    /// The global on/off switch.
    public var enabled: Bool
    /// Paused (for example with the pause shortcut).
    public var paused: Bool
    /// Global dry run: recognize, but mark every event `dryRun`.
    public var dryRun: Bool
    /// The last key press, in the frame timebase. Drives "ignore after typing".
    public var lastKeyDown: Double?
    /// Per-device geometry. Unknown devices use a 16:10 aspect ratio.
    public var devices: [UInt64: DeviceTraits]
    /// Whether the system's tap to click is on (docs/09 §4). When it is off, a tap makes no
    /// click, so tap-family claims don't suppress clicks (docs/04 §7).
    public var tapToClick: Bool

    /// Creates a context.
    public init(
        frontmostBundleID: String? = nil,
        enabled: Bool = true,
        paused: Bool = false,
        dryRun: Bool = false,
        lastKeyDown: Double? = nil,
        devices: [UInt64: DeviceTraits] = [:],
        tapToClick: Bool = true
    ) {
        self.frontmostBundleID = frontmostBundleID
        self.enabled = enabled
        self.paused = paused
        self.dryRun = dryRun
        self.lastKeyDown = lastKeyDown
        self.devices = devices
        self.tapToClick = tapToClick
    }

    /// The traits of `deviceID`, or the 16:10 built-in default.
    func traits(of deviceID: UInt64) -> DeviceTraits {
        devices[deviceID] ?? DeviceTraits()
    }
}

/// What the engine needs to know about a device.
public struct DeviceTraits: Sendable, Hashable {
    /// Width / height of the surface.
    public var aspectRatio: Float
    /// Whether it is a laptop's built-in trackpad (for `edgeIgnoreMargin`).
    public var isBuiltIn: Bool

    /// Creates traits.
    public init(aspectRatio: Float = DeviceInfo.fallbackAspectRatio, isBuiltIn: Bool = true) {
        self.aspectRatio = aspectRatio
        self.isBuiltIn = isBuiltIn
    }

    /// Creates traits from a device description.
    public init(_ device: DeviceInfo) {
        self.init(aspectRatio: device.aspectRatio, isBuiltIn: device.isBuiltIn)
    }

    /// Multiplying a normalized vector by this gives short-axis units (docs/03 §4).
    var scale: SIMD2<Float> {
        let ratio = aspectRatio > 0 ? aspectRatio : DeviceInfo.fallbackAspectRatio
        return ratio >= 1 ? SIMD2(ratio, 1) : SIMD2(1, 1 / ratio)
    }
}

/// The engine's time source (docs/04 §10). Ticks read it; frames carry their own timestamps.
public protocol EngineClock: Sendable {
    /// The current time in seconds. Only differences matter: the engine aligns this clock with
    /// the frame timestamps.
    var now: Double { get }
}

/// The system's monotonic clock (seconds since boot).
public struct MonotonicClock: EngineClock {
    /// Creates the clock.
    public init() {}

    /// Seconds since boot.
    public var now: Double { ProcessInfo.processInfo.systemUptime }
}

extension EngineClock where Self == MonotonicClock {
    /// The system's monotonic clock.
    public static var monotonic: MonotonicClock { MonotonicClock() }
}

/// A clock that only moves when told to. Used by tests and replay.
public final class ManualClock: EngineClock {
    private let time: Mutex<Double>

    /// Creates a clock at `start`.
    public init(start: Double = 0) {
        time = Mutex(start)
    }

    /// The current time.
    public var now: Double { time.withLock { $0 } }

    /// Sets the time.
    public func set(_ value: Double) {
        time.withLock { $0 = value }
    }

    /// Moves the time forward.
    public func advance(by seconds: Double) {
        time.withLock { $0 += seconds }
    }
}
