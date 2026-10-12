import CMultitouch
import Foundation
import Synchronization
import Testing
import TouchCore

@testable import MTSBridge

extension Tag {
    /// Tests that need a real trackpad. Skipped when `CI=true` (docs/11 §1).
    @Tag static var requiresHardware: Self
}

/// Whether hardware tests may run.
let hardwareAvailable = ProcessInfo.processInfo.environment["CI"] != "true"

/// A sink that records what it receives.
final class RecordingSink: FrameSink {
    let frames = Mutex<[TouchFrame]>([])

    func receive(_ frame: TouchFrame) {
        frames.withLock { $0.append(frame) }
    }

    var received: [TouchFrame] { frames.withLock { $0 } }
}

/// Feeds synthetic callbacks through the bridge's dispatch path, without the framework.
@Suite struct BridgeDispatchTests {
    let fakeRef: UInt = 0xDEAD_0000

    private func bridge(with sink: RecordingSink) -> MultitouchBridge {
        let bridge = MultitouchBridge()
        let device = MTDevice(refBits: fakeRef, id: 77, isBuiltIn: true, familyID: 109, surfaceSizeMM: [160, 100])
        bridge.state.withLock { state in
            state.attached[fakeRef] = MultitouchBridge.Attached(device: device, sink: sink)
        }
        return bridge
    }

    private func send(_ touches: [MTTouch], to bridge: MultitouchBridge, ref: UInt? = nil, frame: Int32 = 1) {
        var touches = touches
        touches.withUnsafeMutableBufferPointer { buffer in
            bridge.handleFrame(
                device: UnsafeMutableRawPointer(bitPattern: ref ?? fakeRef),
                touches: buffer.baseAddress,
                count: Int32(buffer.count),
                timestamp: Double(frame) / 120,
                frameNumber: frame
            )
        }
    }

    @Test func routesFramesToTheDeviceSink() {
        let sink = RecordingSink()
        let bridge = bridge(with: sink)
        send([mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.25, y: 0.75)], to: bridge)
        let frame = sink.received.first
        #expect(frame?.deviceID == 77)
        #expect(frame?.touches.first?.phase == .began)
        #expect(frame?.touches.first?.position == [0.25, 0.75])
    }

    @Test func forwardsEmptyFrames() {
        let sink = RecordingSink()
        let bridge = bridge(with: sink)
        bridge.handleFrame(
            device: UnsafeMutableRawPointer(bitPattern: fakeRef), touches: nil, count: 0, timestamp: 2, frameNumber: 5)
        #expect(sink.received.count == 1)
        #expect(sink.received.first?.touches.isEmpty == true)
        #expect(sink.received.first?.frameNumber == 5)
    }

    @Test func ignoresUnknownDevices() {
        let sink = RecordingSink()
        let bridge = bridge(with: sink)
        send([mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.5, y: 0.5)], to: bridge, ref: 0xBEEF_0000)
        bridge.handleFrame(device: nil, touches: nil, count: 0, timestamp: 0, frameNumber: 0)
        #expect(sink.received.isEmpty)
    }

    @Test func disablesItselfWhenTheLayoutLooksWrong() async {
        let sink = RecordingSink()
        let bridge = bridge(with: sink)
        let reason = Mutex<String?>(nil)
        bridge.setFailureHandler { message in reason.withLock { $0 = message } }

        var garbage = mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5, y: 0.5)
        garbage.normalized.position.x = 1e9
        for frame in 0..<LayoutSanityChecker.sampleSize {
            send([garbage], to: bridge, frame: Int32(frame))
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while reason.withLock({ $0 }) == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(reason.withLock { $0 }?.contains("Touch input format not recognized") == true)

        let delivered = sink.received.count
        send([mtTouch(id: 2, state: MTTouchStateMakeTouch, x: 0.5, y: 0.5)], to: bridge)
        #expect(sink.received.count == delivered)  // disabled: nothing more is delivered
    }
}

@Suite(.tags(.requiresHardware), .enabled(if: hardwareAvailable, "needs a Mac with a trackpad; skipped in CI"))
struct HardwareBridgeTests {
    @Test func loadsTheFrameworkAndEnumeratesDevices() throws {
        let bridge = MultitouchBridge.shared
        try bridge.load()
        #expect(bridge.isLoaded)
        let devices = bridge.devices()
        #expect(!devices.isEmpty, "no multitouch device found")
        for device in devices {
            #expect(device.id != 0)
            if let size = device.surfaceSizeMM {
                #expect(size.x > 50 && size.x < 300 && size.y > 30 && size.y < 200)
            }
        }
    }

    // Enumeration only: tests never attach to (and so never start) a real trackpad. The
    // attach/detach contract is covered with fake symbols in `BridgeLifecycleTests`
    // (docs/03 §5.1). Before 1.0.1 a test here started and stopped the real device.
    @Test func enumeratingDoesNotStartAnything() throws {
        let bridge = MultitouchBridge.shared
        try bridge.load()
        for device in bridge.devices() {
            #expect(bridge.startCallCount(deviceID: device.id) == 0)
            #expect(!bridge.isAttached(deviceID: device.id))
        }
    }
}
