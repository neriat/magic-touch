import Synchronization
import Testing

@testable import TouchCore

/// A scriptable stand-in for `MTSBridge.MultitouchBridge`.
final class FakeProvider: MultitouchDeviceProvider {
    struct LoadFailure: Error, CustomStringConvertible {
        var description: String { "Touch input unavailable: test" }
    }

    struct State {
        var connected: [BridgeDevice] = []
        var running: Set<UInt64> = []
        var loadFails = false
        var enumerations = 0
        var starts: [UInt64] = []
        var stops: [UInt64] = []
        var failureHandler: (@Sendable (String) -> Void)?
    }

    let state = Mutex(State())

    init(devices: [BridgeDevice] = [FakeProvider.builtIn]) {
        state.withLock { $0.connected = devices }
    }

    static let builtIn = BridgeDevice(id: 10, isBuiltIn: true, familyID: 109, surfaceSizeMM: [124.8, 76.8])
    static let magic = BridgeDevice(id: 20, isBuiltIn: false, familyID: 130, surfaceSizeMM: [160, 115])

    func load() throws {
        if state.withLock({ $0.loadFails }) { throw LoadFailure() }
    }

    func enumerateDevices() -> [BridgeDevice] {
        state.withLock { state in
            state.enumerations += 1
            return state.connected
        }
    }

    func start(deviceID: UInt64, sink: any FrameSink) -> Bool {
        state.withLock { state in
            guard state.connected.contains(where: { $0.id == deviceID }) else { return false }
            state.running.insert(deviceID)
            state.starts.append(deviceID)
            return true
        }
    }

    func stop(deviceID: UInt64) {
        state.withLock { state in
            state.running.remove(deviceID)
            state.stops.append(deviceID)
        }
    }

    func stopAll() {
        state.withLock { state in
            state.stops.append(contentsOf: state.running.sorted())
            state.running.removeAll()
        }
    }

    func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void) {
        state.withLock { $0.failureHandler = handler }
    }

    var running: Set<UInt64> { state.withLock { $0.running } }
    var enumerations: Int { state.withLock { $0.enumerations } }
    var starts: [UInt64] { state.withLock { $0.starts } }

    func connect(_ devices: [BridgeDevice]) {
        state.withLock { $0.connected = devices }
    }

    func fail(_ reason: String) {
        state.withLock { $0.failureHandler }?(reason)
    }
}

/// A sleep that returns at once but still honors cancellation, so debouncing is testable.
let immediateSleep: @Sendable (Duration) async throws -> Void = { _ in
    await Task.yield()
    try Task.checkCancellation()
}

@MainActor
@Suite struct DeviceManagerTests {
    @Test func startEnumeratesAndStartsEveryDevice() {
        let provider = FakeProvider(devices: [FakeProvider.magic, FakeProvider.builtIn])
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        #expect(manager.status == .running)
        #expect(provider.running == [10, 20])
        #expect(manager.devices.map(\.name) == ["Built-in Trackpad", "Magic Trackpad"])
        #expect(manager.devices.allSatisfy { $0.isRunning })
        #expect(manager.devices.first?.surfaceSizeMM == [124.8, 76.8])
    }

    @Test func reportsUnavailableWhenTheBridgeCannotLoad() {
        let provider = FakeProvider()
        provider.state.withLock { $0.loadFails = true }
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        #expect(manager.status == .unavailable("Touch input unavailable: test"))
        #expect(provider.enumerations == 0)
    }

    @Test func reportsNoDevices() {
        let manager = DeviceManager(provider: FakeProvider(devices: []), sleep: immediateSleep)
        manager.start()
        #expect(manager.status == .noDevices)
        #expect(manager.devices.isEmpty)
    }

    @Test func hotPlugIsDebouncedAndStartsNewDevices() async {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        #expect(provider.enumerations == 1)

        provider.connect([FakeProvider.builtIn, FakeProvider.magic])
        manager.devicesDidChange()
        manager.devicesDidChange()
        manager.devicesDidChange()
        await manager.waitForPendingWork()

        #expect(provider.enumerations == 2)  // three notifications, one re-enumeration
        #expect(provider.running == [10, 20])
        #expect(provider.starts == [10, 20])  // the built-in trackpad was not restarted
        #expect(manager.devices.count == 2)
    }

    @Test func unplugStopsTheRemovedDevice() async {
        let provider = FakeProvider(devices: [FakeProvider.builtIn, FakeProvider.magic])
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()

        provider.connect([FakeProvider.builtIn])
        manager.devicesDidChange()
        await manager.waitForPendingWork()

        #expect(provider.running == [10])
        #expect(manager.devices.map(\.id) == [10])
        #expect(manager.status == .running)

        provider.connect([])
        manager.devicesDidChange()
        await manager.waitForPendingWork()
        #expect(manager.status == .noDevices)
    }

    @Test func sleepStopsAndWakeRestartsEveryDevice() async {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()

        manager.systemWillSleep()
        #expect(provider.running.isEmpty)
        #expect(manager.devices.allSatisfy { !$0.isRunning })

        manager.devicesDidChange()  // ignored while asleep
        manager.systemDidWake()
        await manager.waitForPendingWork()
        #expect(provider.running == [10])
        #expect(provider.starts == [10, 10])
        #expect(manager.devices.allSatisfy { $0.isRunning })
    }

    @Test func disabledDevicesAreListedButNotStarted() {
        let provider = FakeProvider(devices: [FakeProvider.builtIn, FakeProvider.magic])
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        manager.disabledDeviceIDs = [20]
        #expect(provider.running == [10])
        #expect(manager.devices.first { $0.id == 20 }?.enabled == false)
        #expect(manager.devices.first { $0.id == 20 }?.isRunning == false)
        manager.disabledDeviceIDs = []
        #expect(provider.running == [10, 20])
    }

    @Test func bridgeFailureMakesInputUnavailable() async {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        provider.fail("Touch input format not recognized on macOS 27.0.")
        while manager.status == .running { await Task.yield() }
        #expect(manager.status == .unavailable("Touch input format not recognized on macOS 27.0."))
        #expect(provider.running.isEmpty)
    }

    @Test func stopStopsEverything() {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        manager.stop()
        #expect(provider.running.isEmpty)
        #expect(manager.status == .stopped)
    }

    @Test func watchdogRestartsASilentDeviceOnActivity() {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        #expect(manager.noteTrackpadActivity(now: .now + .seconds(2)).isEmpty)
        #expect(provider.starts == [10])  // recently started: not silent yet
        #expect(manager.noteTrackpadActivity(now: .now + .seconds(11)) == [10])
        #expect(provider.starts == [10, 10])
    }

    @Test func watchdogSleepsWithTheSystem() {
        let provider = FakeProvider()
        let manager = DeviceManager(provider: provider, sleep: immediateSleep)
        manager.start()
        manager.systemWillSleep()
        #expect(manager.noteTrackpadActivity(now: .now + .seconds(30)).isEmpty)
    }
}

@Suite struct DeviceWatchdogTests {
    let start = ContinuousClock.now

    @Test func restartsOnlyWhenEveryDeviceIsSilent() {
        let watchdog = DeviceWatchdog()
        let now = start + .seconds(30)
        let running: [UInt64: ContinuousClock.Instant] = [1: start, 2: start]
        #expect(watchdog.devicesToRestart(runningSince: running, lastFrameAt: { _ in nil }, now: now) == [1, 2])
        #expect(
            watchdog.devicesToRestart(
                runningSince: running, lastFrameAt: { $0 == 2 ? now - .seconds(1) : nil }, now: now
            ).isEmpty)
    }

    @Test func givesFreshDevicesTime() {
        let watchdog = DeviceWatchdog(silenceThreshold: .seconds(10))
        #expect(
            watchdog.devicesToRestart(runningSince: [1: start], lastFrameAt: { _ in nil }, now: start + .seconds(9))
                .isEmpty)
        #expect(watchdog.devicesToRestart(runningSince: [:], lastFrameAt: { _ in nil }, now: start).isEmpty)
    }
}

@MainActor
@Suite struct FakeTouchSourceTests {
    @Test func deliversTheRecordingIntoTheHub() throws {
        let source = FakeTouchSource(recording: try FakeTouchSource.demoRecording(), autoplay: false)
        source.start()
        #expect(source.status == .running)
        #expect(source.devices.first?.surfaceSizeMM == [160, 100])
        source.deliverAll()
        #expect(source.hub.stats(device: DemoRecording.deviceID).totalFrames == source.recording.frames.count)
        #expect(source.hub.history.latest(device: DemoRecording.deviceID)?.frame.touches.isEmpty == true)
    }

    @Test func playsBackInRealTime() async throws {
        let source = FakeTouchSource(recording: try FakeTouchSource.demoRecording(), loops: false)
        let stream = source.hub.frames()
        source.start()
        #expect(source.isPlaying)
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first?.frameNumber == source.recording.frames.first?.frameNumber)
        source.stop()
        #expect(!source.isPlaying)
        #expect(source.status == .stopped)
    }

    @Test func reportsNoDevicesWhenAskedTo() {
        let source = FakeTouchSource(recording: FakeTouchSource.emptyRecording, devices: [])
        source.start()
        #expect(source.status == .noDevices)
    }
}
