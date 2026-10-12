/// A multitouch device as reported by the low-level bridge.
public struct BridgeDevice: Sendable, Hashable {
    /// The MultitouchSupport device ID.
    public var id: UInt64
    /// Whether this is the built-in trackpad.
    public var isBuiltIn: Bool
    /// The MultitouchSupport family ID (hardware generation).
    public var familyID: Int32
    /// The surface size in millimetres, if reported.
    public var surfaceSizeMM: SIMD2<Float>?

    /// Creates a device description.
    public init(id: UInt64, isBuiltIn: Bool, familyID: Int32, surfaceSizeMM: SIMD2<Float>?) {
        self.id = id
        self.isBuiltIn = isBuiltIn
        self.familyID = familyID
        self.surfaceSizeMM = surfaceSizeMM
    }
}

/// The low-level device API that ``DeviceManager`` drives (docs/03 §3, §5).
///
/// `MTSBridge.MultitouchBridge` is the live implementation. TouchCore cannot import
/// `MTSBridge` (the bridge depends on TouchCore), so the app passes the bridge in, and
/// tests pass a fake.
///
/// There is deliberately no "stop device" operation (docs/03 §5.1): trackpads are shared with
/// the system's gesture pipeline, so Magic Touch only registers and unregisters its frame
/// callback. A provider calls `MTDeviceStart` at most once per device per process and never
/// calls `MTDeviceStop`.
public protocol MultitouchDeviceProvider: AnyObject, Sendable {
    /// Loads the framework and resolves its symbols. Idempotent.
    func load() throws
    /// Re-enumerates the connected devices.
    func enumerateDevices() -> [BridgeDevice]
    /// Routes frames of `deviceID` to `sink` by registering the frame callback (the first
    /// attach of a device in a process may also start it, once). Returns `false` if the device
    /// is gone.
    @discardableResult
    func attach(deviceID: UInt64, sink: any FrameSink) -> Bool
    /// Stops routing frames of `deviceID`: unregisters the callback. The device keeps running.
    func detach(deviceID: UInt64)
    /// Unregisters every callback. No device is stopped.
    func detachAll()
    /// Sets the handler called (on any thread) when the bridge disables itself, for example
    /// after a failed layout sanity check. The argument is a user-facing reason.
    func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void)
}
