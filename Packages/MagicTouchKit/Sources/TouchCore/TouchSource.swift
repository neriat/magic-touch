import Observation
import os

/// The state of a ``TouchSource``.
public enum TouchSourceStatus: Sendable, Hashable {
    /// Not started yet, or stopped.
    case stopped
    /// Started, with at least one device running.
    case running
    /// Started, but no multitouch device is connected. Hot-plug is still watched.
    case noDevices
    /// Touch input cannot work; the associated value is the reason, for the issue banner.
    case unavailable(String)
}

/// Something that produces touch frames for the engine and the visualizers.
///
/// ``DeviceManager`` is the live implementation; ``FakeTouchSource`` plays back a recording
/// for previews, UI tests and unit tests.
@MainActor
public protocol TouchSource: AnyObject, Observable {
    /// The known devices.
    var devices: [DeviceInfo] { get }
    /// Whether touch input works.
    var status: TouchSourceStatus { get }
    /// Every frame of every device. Subscribe with `hub.frames()`; read recent frames without
    /// observation from `hub.history`.
    nonisolated var hub: FrameHub { get }
    /// Starts delivering frames.
    func start()
    /// Stops delivering frames.
    func stop()
}

/// Loggers for TouchCore (subsystem `com.magictouch.app`).
enum TouchCoreLog {
    /// Device enumeration, hot-plug, sleep/wake and the watchdog.
    static let devices = Logger(subsystem: "com.magictouch.app", category: "devices")
}
