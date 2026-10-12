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
public protocol MultitouchDeviceProvider: AnyObject, Sendable {
    /// Loads the framework and resolves its symbols. Idempotent.
    func load() throws
    /// Re-enumerates the connected devices.
    func enumerateDevices() -> [BridgeDevice]
    /// Starts delivering frames of `deviceID` to `sink`. Returns `false` if the device is gone.
    @discardableResult
    func start(deviceID: UInt64, sink: any FrameSink) -> Bool
    /// Stops delivering frames of `deviceID`.
    func stop(deviceID: UInt64)
    /// Stops every device.
    func stopAll()
    /// Sets the handler called (on any thread) when the bridge disables itself, for example
    /// after a failed layout sanity check. The argument is a user-facing reason.
    func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void)
}
