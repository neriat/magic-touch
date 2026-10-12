import CMultitouch
import CoreFoundation
import Darwin
import Dispatch
import Foundation
import Synchronization
import TouchCore
import os

/// A MultitouchSupport device from the latest enumeration (docs/03 §3).
public struct MTDevice: Sendable, Hashable {
    /// The `MTDeviceRef`, as a bit pattern. It stays valid while the bridge retains the list
    /// it came from.
    let refBits: UInt
    /// The MultitouchSupport device ID.
    public let id: UInt64
    /// Whether this is the built-in trackpad.
    public let isBuiltIn: Bool
    /// The hardware family ID.
    public let familyID: Int32
    /// Width and height in millimetres, if reported.
    public let surfaceSizeMM: SIMD2<Float>?

    var ref: MTDeviceRef? { UnsafeMutableRawPointer(bitPattern: refBits) }

    /// The device as the provider protocol describes it.
    public var bridgeDevice: BridgeDevice {
        BridgeDevice(id: id, isBuiltIn: isBuiltIn, familyID: familyID, surfaceSizeMM: surfaceSizeMM)
    }
}

/// The bridge to the private MultitouchSupport framework (docs/03 §3).
///
/// This is the only type in the project that touches private API. It loads the framework at
/// runtime with `dlopen`/`dlsym`, enumerates devices, and routes each device's frames to a
/// ``FrameSink``. C callbacks cannot capture context, so there is one shared instance and
/// one global callback that looks the sink up by device pointer.
///
/// **The bridge never stops a device** (docs/03 §5.1). Trackpads are shared with the system's
/// gesture pipeline, and `MTDeviceStop` (alone or in many start/stop cycles from many
/// processes) left a built-in trackpad without system gestures until a restart. So:
/// - listening is `MTRegisterContactFrameCallback`, and "stop listening" is
///   `MTUnregisterContactFrameCallback` only;
/// - `MTDeviceStart` is called at most once per device per process (and only when the
///   device object does not already report running), and is never paired with a stop;
/// - the device reference and the `CFArray` it came from stay alive for the life of the
///   process, so every re-registration (sleep/wake, hot-plug, watchdog) reuses the object
///   this process already started.
///
/// `MTDeviceStop` is not even resolved, except by the DEBUG-only `mtctl dump --legacy-stop`
/// repro switch (`MTSBridge+LegacyStop.swift`).
public final class MultitouchBridge: @unchecked Sendable {
    /// The shared bridge.
    public static let shared = MultitouchBridge()

    /// Why the bridge cannot work.
    public enum LoadError: Error, Equatable, CustomStringConvertible {
        /// `dlopen` failed.
        case frameworkMissing
        /// `dlsym` failed for the named symbol.
        case symbolMissing(String)
        /// The compiled `MTTouch` layout does not match what this build expects, or the
        /// sanity check rejected the first contacts.
        case layoutMismatch

        /// A user-facing description, used for the "Touch input unavailable" issue.
        public var description: String {
            switch self {
            case .frameworkMissing:
                "Touch input unavailable: MultitouchSupport could not be loaded."
            case .symbolMissing(let name):
                "Touch input unavailable: MultitouchSupport is missing \(name)."
            case .layoutMismatch:
                "Touch input format not recognized on macOS \(MultitouchBridge.osVersion). Try updating Magic Touch."
            }
        }
    }

    static let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

    /// The resolved C functions. There is deliberately no `stop`.
    struct Symbols: @unchecked Sendable {  // C function pointers, immutable after load
        let createList: MTDeviceCreateList_t
        let register: MTRegisterContactFrameCallback_t
        let unregister: MTUnregisterContactFrameCallback_t
        let start: MTDeviceStart_t
        let isBuiltIn: MTDeviceIsBuiltIn_t
        let surfaceDimensions: MTDeviceGetSensorSurfaceDimensions_t
        let familyID: MTDeviceGetFamilyID_t
        let deviceID: MTDeviceGetDeviceID_t
        let isRunning: MTDeviceIsRunning_t
    }

    /// A device this process holds: the reference every register call uses, the list that keeps
    /// it alive, and whether this process already dealt with `MTDeviceStart` for it.
    struct Held: @unchecked Sendable {  // CFArray is immutable here
        let device: MTDevice
        let list: CFArray  // keeps `device.ref` alive; never released while the device is held
        var startHandled = false
    }

    /// A device whose frames go to a sink (its callback is registered).
    struct Attached: @unchecked Sendable {
        let device: MTDevice
        let sink: any FrameSink
        var converter = MTTouchConverter()
        var sanity = LayoutSanityChecker()
    }

    /// What one enumeration found, and the held devices it dropped.
    private struct Enumeration {
        var found: [MTDevice] = []
        var gone: [MTDevice] = []
        var symbols: Symbols?
    }

    /// What ``attach(_:sink:alwaysStart:)`` must do outside the lock.
    private struct AttachPlan {
        let symbols: Symbols
        let target: MTDevice
        let register: Bool
        let needsStart: Bool
    }

    struct State {
        var symbols: Symbols?
        var list: CFArray?
        /// Held devices by device ID. Built-in devices are held for the life of the process; an
        /// external one is released only when it disappears from an enumeration (unplugged).
        var held: [UInt64: Held] = [:]
        /// Registered callbacks, keyed by `MTDeviceRef` bit pattern (the callback lookup).
        var attached: [UInt: Attached] = [:]
        /// How often this process called `MTDeviceStart`, per device ID (diagnostics and tests).
        var startCalls: [UInt64: Int] = [:]
        var failureHandler: (@Sendable (String) -> Void)?
        var isDisabled = false
    }

    let state = Mutex(State())
    let logger = Logger(subsystem: "com.magictouch.app", category: "bridge")

    init() {}

    /// A bridge with injected symbols, for tests that must not touch real hardware.
    init(symbols: Symbols) {
        state.withLock { $0.symbols = symbols }
    }

    /// The running macOS version as "major.minor".
    static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
    }

    /// Whether ``load()`` succeeded.
    public var isLoaded: Bool {
        state.withLock { $0.symbols != nil }
    }

    /// Loads the framework and resolves every symbol. Idempotent.
    public func load() throws {
        if isLoaded { return }
        guard cmt_mttouch_size() == Int(CMT_MTTOUCH_EXPECTED_SIZE),
            MemoryLayout<MTTouch>.stride == Int(CMT_MTTOUCH_EXPECTED_SIZE)
        else {
            throw LoadError.layoutMismatch
        }
        guard let handle = dlopen(Self.frameworkPath, RTLD_NOW) else {
            logger.error("dlopen failed: \(String(cString: dlerror()), privacy: .public)")
            throw LoadError.frameworkMissing
        }
        func resolve<T>(_ name: String, as type: T.Type) throws -> T {
            guard let symbol = dlsym(handle, name) else { throw LoadError.symbolMissing(name) }
            return unsafeBitCast(symbol, to: type)
        }
        let symbols = try Symbols(
            createList: resolve("MTDeviceCreateList", as: MTDeviceCreateList_t.self),
            register: resolve("MTRegisterContactFrameCallback", as: MTRegisterContactFrameCallback_t.self),
            unregister: resolve("MTUnregisterContactFrameCallback", as: MTUnregisterContactFrameCallback_t.self),
            start: resolve("MTDeviceStart", as: MTDeviceStart_t.self),
            isBuiltIn: resolve("MTDeviceIsBuiltIn", as: MTDeviceIsBuiltIn_t.self),
            surfaceDimensions: resolve(
                "MTDeviceGetSensorSurfaceDimensions", as: MTDeviceGetSensorSurfaceDimensions_t.self),
            familyID: resolve("MTDeviceGetFamilyID", as: MTDeviceGetFamilyID_t.self),
            deviceID: resolve("MTDeviceGetDeviceID", as: MTDeviceGetDeviceID_t.self),
            isRunning: resolve("MTDeviceIsRunning", as: MTDeviceIsRunning_t.self)
        )
        state.withLock { state in
            state.symbols = symbols
            state.isDisabled = false
        }
        logger.info("MultitouchSupport loaded")
    }

    /// Re-enumerates the connected devices with `MTDeviceCreateList`.
    ///
    /// A device this process already holds keeps the reference it was first seen with (so it
    /// is never started twice); only new devices take their reference from the new list. An
    /// external device missing from the list is released (its callback unregistered — never
    /// stopped). Built-in devices are never released.
    public func devices() -> [MTDevice] {
        let result: Enumeration = state.withLock { state in
            guard let symbols = state.symbols, let list = symbols.createList()?.takeRetainedValue() else {
                return Enumeration()
            }
            var found: [MTDevice] = []
            for index in 0..<CFArrayGetCount(list) {
                guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
                let fresh = Self.describe(UnsafeMutableRawPointer(mutating: raw), symbols: symbols)
                guard !found.contains(where: { $0.id == fresh.id }) else { continue }
                if let held = state.held[fresh.id] {
                    found.append(held.device)
                } else {
                    state.held[fresh.id] = Held(device: fresh, list: list)
                    found.append(fresh)
                }
            }
            state.list = list
            let foundIDs = Set(found.map(\.id))
            var gone: [MTDevice] = []
            for (id, held) in state.held where !foundIDs.contains(id) && !held.device.isBuiltIn {
                state.held[id] = nil
                if state.attached.removeValue(forKey: held.device.refBits) != nil { gone.append(held.device) }
            }
            return Enumeration(found: found, gone: gone, symbols: symbols)
        }
        if let symbols = result.symbols {
            for device in result.gone {
                guard let ref = device.ref else { continue }
                symbols.unregister(ref, mtFrameCallback)
                logger.info("Device \(device.id, privacy: .public) disappeared; callback unregistered")
            }
        }
        return result.found
    }

    private static func describe(_ ref: MTDeviceRef, symbols: Symbols) -> MTDevice {
        var deviceID: UInt64 = 0
        var familyID: Int32 = 0
        var width: Int32 = 0
        var height: Int32 = 0
        _ = symbols.deviceID(ref, &deviceID)
        _ = symbols.familyID(ref, &familyID)
        let dimensionStatus = symbols.surfaceDimensions(ref, &width, &height)
        let size: SIMD2<Float>? =
            dimensionStatus == 0 && width > 0 && height > 0
            ? SIMD2(Float(width) / 100, Float(height) / 100) : nil
        return MTDevice(
            refBits: UInt(bitPattern: ref),
            id: deviceID,
            isBuiltIn: symbols.isBuiltIn(ref),
            familyID: familyID,
            surfaceSizeMM: size
        )
    }

    /// Routes `device`'s frames to `sink` by registering the frame callback.
    ///
    /// The first attach of a device in this process also calls `MTDeviceStart(ref, 0)` unless
    /// the device object already reports running; later attaches only re-register. Nothing
    /// here ever stops the device.
    ///
    /// - Returns: `false` if the bridge is not loaded or is disabled.
    @discardableResult
    public func attach(_ device: MTDevice, sink: any FrameSink) -> Bool {
        attach(device, sink: sink, alwaysStart: false)
    }

    func attach(_ device: MTDevice, sink: any FrameSink, alwaysStart: Bool) -> Bool {
        let plan: AttachPlan? = state.withLock { state in
            guard let symbols = state.symbols, !state.isDisabled else { return nil }
            // Always use the reference this process holds for the device, so a re-enumeration
            // never leads to a second start on a new device object.
            var held = state.held[device.id] ?? Held(device: device, list: state.list ?? ([] as CFArray))
            let target = held.device
            guard target.ref != nil else { return nil }
            if let existing = state.attached[target.refBits] {
                // Already registered: just route to the new sink.
                if existing.sink !== sink { state.attached[target.refBits] = Attached(device: target, sink: sink) }
                return AttachPlan(symbols: symbols, target: target, register: false, needsStart: false)
            }
            state.attached[target.refBits] = Attached(device: target, sink: sink)
            let needsStart = alwaysStart || !held.startHandled
            held.startHandled = true
            state.held[device.id] = held
            return AttachPlan(symbols: symbols, target: target, register: true, needsStart: needsStart)
        }
        guard let plan, let ref = plan.target.ref else { return false }
        let (symbols, target) = (plan.symbols, plan.target)
        guard plan.register else { return true }
        symbols.register(ref, mtFrameCallback)
        guard plan.needsStart else {
            logger.info("Re-registered device \(target.id, privacy: .public) (no start)")
            return true
        }
        if !alwaysStart, symbols.isRunning(ref) {
            logger.info("Device \(target.id, privacy: .public) already running; not starting it")
            return true
        }
        let status = symbols.start(ref, 0)
        state.withLock { $0.startCalls[target.id, default: 0] += 1 }
        if status != 0 {
            logger.error("MTDeviceStart(\(target.id, privacy: .public)) returned \(status, privacy: .public)")
        }
        logger.info("Started device \(target.id, privacy: .public) (once for this process)")
        return true
    }

    /// Stops routing `device`'s frames: unregisters its callback. The device keeps running.
    public func detach(_ device: MTDevice) {
        detach(where: { $0.device.id == device.id })
    }

    /// Unregisters every callback. No device is stopped.
    public func detachAll() {
        detach(where: { _ in true })
    }

    /// Whether frames of the device with `deviceID` are routed to a sink.
    public func isAttached(deviceID: UInt64) -> Bool {
        state.withLock { state in state.attached.values.contains { $0.device.id == deviceID } }
    }

    /// How often this process called `MTDeviceStart` for `deviceID` (0 or 1 outside the
    /// legacy repro switch).
    public func startCallCount(deviceID: UInt64) -> Int {
        state.withLock { $0.startCalls[deviceID] ?? 0 }
    }

    /// Unregisters the matching callbacks and returns the devices that were attached.
    @discardableResult
    func detach(where predicate: (Attached) -> Bool) -> [MTDevice] {
        let detaching: (Symbols, [Attached])? = state.withLock { state in
            guard let symbols = state.symbols else { return nil }
            let matches = state.attached.filter { predicate($0.value) }
            for key in matches.keys { state.attached[key] = nil }
            return (symbols, Array(matches.values))
        }
        guard let (symbols, devices) = detaching else { return [] }
        for attached in devices {
            guard let ref = attached.device.ref else { continue }
            symbols.unregister(ref, mtFrameCallback)  // never MTDeviceStop (docs/03 §5.1)
            logger.info("Unregistered device \(attached.device.id, privacy: .public) (device left running)")
        }
        return devices.map(\.device)
    }
}

extension MultitouchBridge: MultitouchDeviceProvider {
    /// Re-enumerates devices for ``DeviceManager``.
    public func enumerateDevices() -> [BridgeDevice] {
        devices().map(\.bridgeDevice)
    }

    /// Attaches the device with `deviceID` from the latest enumeration.
    @discardableResult
    public func attach(deviceID: UInt64, sink: any FrameSink) -> Bool {
        var device = state.withLock { $0.held[deviceID]?.device }
        if device == nil {
            device = devices().first { $0.id == deviceID }
        }
        guard let device else { return false }
        return attach(device, sink: sink)
    }

    /// Unregisters the callback of the device with `deviceID`.
    public func detach(deviceID: UInt64) {
        detach(where: { $0.device.id == deviceID })
    }

    /// Sets the handler called when the sanity check disables the bridge.
    public func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void) {
        state.withLock { $0.failureHandler = handler }
    }
}

/// Facts about the compiled `CMultitouch` header.
public enum MTSBridgeModule {
    /// The struct layout version declared by the `CMultitouch` header.
    public static var headerLayoutVersion: Int32 {
        cmt_header_layout_version()
    }

    /// `sizeof(MTTouch)` as compiled by the C target.
    public static var mtTouchSize: Int {
        cmt_mttouch_size()
    }
}
