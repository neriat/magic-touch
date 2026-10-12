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

    struct Symbols: @unchecked Sendable {  // C function pointers, immutable after load
        let createList: MTDeviceCreateList_t
        let register: MTRegisterContactFrameCallback_t
        let unregister: MTUnregisterContactFrameCallback_t
        let start: MTDeviceStart_t
        let stop: MTDeviceStop_t
        let isBuiltIn: MTDeviceIsBuiltIn_t
        let surfaceDimensions: MTDeviceGetSensorSurfaceDimensions_t
        let familyID: MTDeviceGetFamilyID_t
        let deviceID: MTDeviceGetDeviceID_t
        let isRunning: MTDeviceIsRunning_t
    }

    struct Running: @unchecked Sendable {  // CFArray is immutable here
        let device: MTDevice
        let list: CFArray  // keeps `device.ref` alive
        let sink: any FrameSink
        var converter = MTTouchConverter()
        var sanity = LayoutSanityChecker()
    }

    struct State {
        var symbols: Symbols?
        var list: CFArray?
        var devices: [UInt64: MTDevice] = [:]
        var running: [UInt: Running] = [:]  // keyed by MTDeviceRef bit pattern
        var failureHandler: (@Sendable (String) -> Void)?
        var isDisabled = false
    }

    let state = Mutex(State())
    private let logger = Logger(subsystem: "com.magictouch.app", category: "bridge")

    init() {}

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
            stop: resolve("MTDeviceStop", as: MTDeviceStop_t.self),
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
    /// The returned list is retained by the bridge, so the device references stay valid.
    /// Running devices keep the reference (and list) they were started with.
    public func devices() -> [MTDevice] {
        state.withLock { state in
            guard let symbols = state.symbols, let list = symbols.createList()?.takeRetainedValue() else {
                return []
            }
            var found: [MTDevice] = []
            for index in 0..<CFArrayGetCount(list) {
                guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
                let ref = UnsafeMutableRawPointer(mutating: raw)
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
                found.append(
                    MTDevice(
                        refBits: UInt(bitPattern: ref),
                        id: deviceID,
                        isBuiltIn: symbols.isBuiltIn(ref),
                        familyID: familyID,
                        surfaceSizeMM: size
                    )
                )
            }
            state.list = list
            state.devices = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return found
        }
    }

    /// Starts `device` and routes its frames to `sink`.
    ///
    /// - Returns: `false` if the bridge is not loaded or is disabled.
    @discardableResult
    public func start(_ device: MTDevice, sink: any FrameSink) -> Bool {
        let started: (Symbols, MTDeviceRef)? = state.withLock { state in
            guard let symbols = state.symbols, !state.isDisabled, let ref = device.ref else { return nil }
            guard state.running[device.refBits] == nil else { return nil }
            let list = state.list ?? ([] as CFArray)
            state.running[device.refBits] = Running(device: device, list: list, sink: sink)
            return (symbols, ref)
        }
        guard let (symbols, ref) = started else { return false }
        symbols.register(ref, mtFrameCallback)
        let status = symbols.start(ref, 0)
        if status != 0 {
            logger.error("MTDeviceStart(\(device.id, privacy: .public)) returned \(status, privacy: .public)")
        }
        logger.info("Started device \(device.id, privacy: .public)")
        return true
    }

    /// Stops `device` and forgets its sink.
    public func stop(_ device: MTDevice) {
        stop(where: { $0.device.id == device.id })
    }

    /// Stops every running device.
    public func stopAll() {
        stop(where: { _ in true })
    }

    /// Whether the device with `deviceID` is started by this bridge.
    public func isRunning(deviceID: UInt64) -> Bool {
        state.withLock { state in state.running.values.contains { $0.device.id == deviceID } }
    }

    private func stop(where predicate: (Running) -> Bool) {
        let stopping: (Symbols, [Running])? = state.withLock { state in
            guard let symbols = state.symbols else { return nil }
            let matches = state.running.filter { predicate($0.value) }
            for key in matches.keys { state.running[key] = nil }
            return (symbols, Array(matches.values))
        }
        guard let (symbols, devices) = stopping else { return }
        for running in devices {
            guard let ref = running.device.ref else { continue }
            symbols.unregister(ref, mtFrameCallback)
            _ = symbols.stop(ref)
            logger.info("Stopped device \(running.device.id, privacy: .public)")
            _ = running.list  // the list must outlive the stop call
        }
    }

    // MARK: - Callback path (MT thread)

    private enum Outcome {
        case deliver(any FrameSink, TouchFrame)
        case failed((@Sendable (String) -> Void)?)
        case ignore
    }

    /// Handles one contact frame. Called on the MultitouchSupport thread, so it does only
    /// O(touches) work under the lock and calls the sink outside it.
    func handleFrame(
        device: MTDeviceRef?,
        touches: UnsafeMutablePointer<MTTouch>?,
        count: Int32,
        timestamp: Double,
        frameNumber: Int32
    ) {
        guard let device else { return }
        let key = UInt(bitPattern: device)
        let buffer = UnsafeBufferPointer(start: touches, count: touches == nil ? 0 : max(0, Int(count)))
        let outcome: Outcome = state.withLock { state in
            guard !state.isDisabled, state.running[key] != nil else { return .ignore }
            if state.running[key]?.sanity.verdict == .checking {
                state.running[key]?.sanity.inspect(buffer)
                if state.running[key]?.sanity.verdict == .failed {
                    state.isDisabled = true
                    return .failed(state.failureHandler)
                }
            }
            guard let deviceID = state.running[key]?.device.id,
                let frame = state.running[key]?.converter.convert(
                    buffer, deviceID: deviceID, timestamp: timestamp, frameNumber: frameNumber
                ),
                let sink = state.running[key]?.sink
            else { return .ignore }
            return .deliver(sink, frame)
        }
        switch outcome {
        case .deliver(let sink, let frame):
            sink.receive(frame)
        case .failed(let handler):
            // Stopping a device from inside its own callback can deadlock; hop off the MT thread.
            DispatchQueue.global(qos: .utility).async { [self] in
                logger.error("MTTouch layout sanity check failed; disabling touch input")
                stopAll()
                handler?(LoadError.layoutMismatch.description)
            }
        case .ignore:
            break
        }
    }
}

/// The single C callback registered for every device (docs/03 §3). Must return 0.
private func mtFrameCallback(
    _ device: MTDeviceRef?,
    _ touches: UnsafeMutablePointer<MTTouch>?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32
) -> Int32 {
    MultitouchBridge.shared.handleFrame(
        device: device, touches: touches, count: count, timestamp: timestamp, frameNumber: frame
    )
    return 0
}

extension MultitouchBridge: MultitouchDeviceProvider {
    /// Re-enumerates devices for ``DeviceManager``.
    public func enumerateDevices() -> [BridgeDevice] {
        devices().map(\.bridgeDevice)
    }

    /// Starts the device with `deviceID` from the latest enumeration.
    @discardableResult
    public func start(deviceID: UInt64, sink: any FrameSink) -> Bool {
        var device = state.withLock { $0.devices[deviceID] }
        if device == nil {
            device = devices().first { $0.id == deviceID }
        }
        guard let device else { return false }
        return start(device, sink: sink)
    }

    /// Stops the device with `deviceID`.
    public func stop(deviceID: UInt64) {
        stop(where: { $0.device.id == deviceID })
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
