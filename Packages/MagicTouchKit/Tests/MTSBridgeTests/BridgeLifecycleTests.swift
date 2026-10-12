import CMultitouch
import CoreFoundation
import Foundation
import Synchronization
import Testing
import TouchCore

@testable import MTSBridge

/// A fake MultitouchSupport: C functions that record every call. No real device is touched.
///
/// Each `MTDeviceCreateList` returns *new* device references (a new "generation"), as the real
/// framework may, so the tests can check that the bridge keeps using the object it holds.
enum FakeMT {
    struct Log {
        var connected: [UInt64] = []  // device IDs; ID 1 is built in
        var generation: UInt = 0
        var registers: [UInt] = []
        var unregisters: [UInt] = []
        var starts: [UInt] = []
        var running: Set<UInt> = []
    }

    static let log = Mutex(Log())

    static func ref(id: UInt64, generation: UInt) -> UInt { (generation << 32) | (UInt(id) << 4) }
    static func id(of bits: UInt) -> UInt64 { UInt64((bits & 0xFFFF_FFFF) >> 4) }

    static func reset(connected: [UInt64]) {
        log.withLock { $0 = Log(connected: connected) }
    }

    static var starts: [UInt64] { log.withLock { $0.starts.map(id(of:)) } }
    static var registers: [UInt] { log.withLock { $0.registers } }
    static var unregisters: [UInt] { log.withLock { $0.unregisters } }

    static let symbols = MultitouchBridge.Symbols(
        createList: {
            let array = CFArrayCreateMutable(nil, 0, nil)
            let refs: [UInt] = FakeMT.log.withLock { log in
                log.generation += 1
                return log.connected.map { FakeMT.ref(id: $0, generation: log.generation) }
            }
            for bits in refs { CFArrayAppendValue(array, UnsafeRawPointer(bitPattern: bits)) }
            return array.map { Unmanaged.passRetained($0) }
        },
        register: { ref, _ in
            FakeMT.log.withLock { $0.registers.append(UInt(bitPattern: ref)) }
        },
        unregister: { ref, _ in
            FakeMT.log.withLock { $0.unregisters.append(UInt(bitPattern: ref)) }
        },
        start: { ref, _ in
            FakeMT.log.withLock { log in
                log.starts.append(UInt(bitPattern: ref))
                log.running.insert(UInt(bitPattern: ref))
            }
            return 0
        },
        isBuiltIn: { ref in FakeMT.id(of: UInt(bitPattern: ref)) == 1 },
        surfaceDimensions: { _, width, height in
            width?.pointee = 16000
            height?.pointee = 10000
            return 0
        },
        familyID: { _, family in
            family?.pointee = 109
            return 0
        },
        deviceID: { ref, deviceID in
            deviceID?.pointee = FakeMT.id(of: UInt(bitPattern: ref))
            return 0
        },
        isRunning: { ref in FakeMT.log.withLock { $0.running.contains(UInt(bitPattern: ref)) } }
    )
}

/// The device contract of docs/03 §5.1, on the real bridge code with fake symbols: never stop,
/// start at most once per device per process, re-register on every lifecycle event.
@Suite(.serialized) struct BridgeLifecycleTests {
    private func bridge(connected: [UInt64]) -> MultitouchBridge {
        FakeMT.reset(connected: connected)
        return MultitouchBridge(symbols: FakeMT.symbols)
    }

    @Test func reattachingOnlyReregisters() throws {
        let bridge = bridge(connected: [1])
        let sink = RecordingSink()
        let device = try #require(bridge.devices().first)
        #expect(bridge.attach(device, sink: sink))
        bridge.detachAll()
        #expect(bridge.attach(device, sink: sink))
        bridge.detach(device)
        #expect(bridge.attach(device, sink: sink))
        #expect(FakeMT.starts == [1])
        #expect(FakeMT.registers.count == 3)
        #expect(FakeMT.unregisters.count == 2)
        #expect(bridge.startCallCount(deviceID: 1) == 1)
        #expect(bridge.isAttached(deviceID: 1))
    }

    @Test func attachingTwiceDoesNotRegisterTwice() throws {
        let bridge = bridge(connected: [1])
        let device = try #require(bridge.devices().first)
        #expect(bridge.attach(device, sink: RecordingSink()))
        #expect(bridge.attach(device, sink: RecordingSink()))
        #expect(FakeMT.registers.count == 1)
        #expect(FakeMT.starts == [1])
    }

    @Test func reenumerationKeepsTheHeldDeviceObject() throws {
        let bridge = bridge(connected: [1, 2])
        let sink = RecordingSink()
        let first = bridge.devices()
        for device in first { bridge.attach(device, sink: sink) }
        bridge.detachAll()  // sleep
        let second = bridge.devices()  // wake: the framework hands out new references
        #expect(second == first)
        for device in second { bridge.attach(device, sink: sink) }
        #expect(Set(FakeMT.registers) == Set(first.map(\.refBits)))
        #expect(FakeMT.starts.sorted() == [1, 2])
    }

    @Test func providerAttachSurvivesManyLifecycles() {
        let bridge = bridge(connected: [1, 2])
        let sink = RecordingSink()
        _ = bridge.enumerateDevices()
        for _ in 0..<10 {
            #expect(bridge.attach(deviceID: 1, sink: sink))
            #expect(bridge.attach(deviceID: 2, sink: sink))
            _ = bridge.enumerateDevices()
            bridge.detach(deviceID: 1)
            bridge.detachAll()
        }
        #expect(FakeMT.starts.sorted() == [1, 2])
        #expect(FakeMT.registers.count == 20)
        #expect(FakeMT.unregisters.count == 20)
    }

    @Test func aBuiltInDeviceIsNeverReleasedOrStartedAgain() {
        let bridge = bridge(connected: [1])
        let sink = RecordingSink()
        _ = bridge.enumerateDevices()
        #expect(bridge.attach(deviceID: 1, sink: sink))
        FakeMT.log.withLock { $0.connected = [] }
        #expect(bridge.enumerateDevices().isEmpty)  // a glitch: the built-in pad is missing
        FakeMT.log.withLock { $0.connected = [1] }
        _ = bridge.enumerateDevices()
        bridge.detachAll()
        #expect(bridge.attach(deviceID: 1, sink: sink))
        #expect(FakeMT.starts == [1])
    }

    @Test func anUnpluggedExternalDeviceIsUnregisteredAndAReplugIsANewDevice() {
        let bridge = bridge(connected: [1, 2])
        let sink = RecordingSink()
        _ = bridge.enumerateDevices()
        #expect(bridge.attach(deviceID: 2, sink: sink))
        FakeMT.log.withLock { $0.connected = [1] }
        _ = bridge.enumerateDevices()  // unplugged: callback unregistered, never stopped
        #expect(!bridge.isAttached(deviceID: 2))
        #expect(FakeMT.unregisters.map(FakeMT.id(of:)) == [2])
        FakeMT.log.withLock { $0.connected = [1, 2] }
        _ = bridge.enumerateDevices()
        #expect(bridge.attach(deviceID: 2, sink: sink))  // a new IOKit device: one start of its own
        #expect(FakeMT.starts == [2, 2])
        #expect(bridge.startCallCount(deviceID: 2) == 2)
    }

    @Test func aDeviceThatAlreadyRunsIsNotStarted() throws {
        let bridge = bridge(connected: [1])
        let device = try #require(bridge.devices().first)
        FakeMT.log.withLock { _ = $0.running.insert(device.refBits) }
        #expect(bridge.attach(device, sink: RecordingSink()))
        #expect(FakeMT.starts.isEmpty)
        #expect(FakeMT.registers == [device.refBits])
    }

    /// A regression guard: the only code that can resolve `MTDeviceStop` is the DEBUG-only
    /// `--legacy-stop` repro switch.
    @Test func onlyTheDebugReproSwitchCanResolveMTDeviceStop() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var resolvers: [String] = []
        for case let url as URL in enumerator where ["swift", "c", "h", "m"].contains(url.pathExtension) {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("\"MTDeviceStop\"") || text.contains("MTDeviceStop_t") {
                resolvers.append(url.lastPathComponent)
            }
        }
        #expect(resolvers == ["MTSBridge+LegacyStop.swift"])
        let legacy = try String(
            contentsOf: sources.appending(path: "MTSBridge/MTSBridge+LegacyStop.swift"), encoding: .utf8)
        #expect(legacy.hasPrefix("#if DEBUG"))
    }

    @Test func nothingHappensBeforeLoad() {
        let bridge = MultitouchBridge()
        FakeMT.reset(connected: [1])
        #expect(bridge.devices().isEmpty)
        #expect(!bridge.attach(deviceID: 1, sink: RecordingSink()))
        bridge.detachAll()
        #expect(FakeMT.registers.isEmpty && FakeMT.starts.isEmpty)
    }
}
