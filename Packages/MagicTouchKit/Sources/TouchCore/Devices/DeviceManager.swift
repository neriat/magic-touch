import Observation

/// Owns the multitouch devices: enumeration, start/stop, hot-plug, sleep/wake and the
/// watchdog (docs/03 §5).
///
/// The OS notifications live in `SystemIntegration` (`DeviceEventMonitor`), which calls
/// ``devicesDidChange()``, ``systemWillSleep()`` and ``systemDidWake()``. This keeps
/// TouchCore free of AppKit and lets tests drive the logic with a fake provider.
@MainActor
@Observable
public final class DeviceManager: TouchSource {
    /// How long hot-plug notifications are debounced before re-enumerating.
    public static let hotPlugDebounce: Duration = .milliseconds(500)
    /// How long to wait after wake before restarting the devices.
    public static let wakeDelay: Duration = .seconds(1)

    /// The known devices.
    public private(set) var devices: [DeviceInfo] = []
    /// Whether touch input works.
    public private(set) var status: TouchSourceStatus = .stopped
    /// IDs of devices the user disabled (Settings ▸ Devices, M7). Disabled devices are listed
    /// but not started.
    public var disabledDeviceIDs: Set<UInt64> = [] {
        didSet { if isStarted { rescan() } }
    }

    /// Every frame of every device.
    public nonisolated let hub: FrameHub

    @ObservationIgnored private let provider: any MultitouchDeviceProvider
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var pendingWork: Task<Void, Never>?
    @ObservationIgnored private var running: [UInt64: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var watchdog = DeviceWatchdog()

    /// Creates a manager.
    ///
    /// - Parameters:
    ///   - provider: The bridge to drive, usually `MultitouchBridge.shared`.
    ///   - hub: The hub that receives every frame.
    ///   - sleep: Waits for a duration; tests inject an immediate version.
    public init(
        provider: any MultitouchDeviceProvider,
        hub: FrameHub = FrameHub(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.provider = provider
        self.hub = hub
        self.sleep = sleep
    }

    /// Loads the bridge, enumerates and starts the devices.
    public func start() {
        guard !isStarted else { return }
        do {
            try provider.load()
        } catch {
            TouchCoreLog.devices.error("Could not load the bridge: \(String(describing: error), privacy: .public)")
            status = .unavailable(String(describing: error))
            return
        }
        provider.setFailureHandler { [weak self] reason in
            Task { @MainActor in self?.bridgeDidFail(reason) }
        }
        isStarted = true
        isAsleep = false
        rescan()
    }

    /// Stops every device.
    public func stop() {
        pendingWork?.cancel()
        pendingWork = nil
        provider.stopAll()
        running.removeAll()
        isStarted = false
        markRunning()
        if case .unavailable = status { return }
        status = .stopped
    }

    /// Call when IOKit reports a multitouch device appeared or disappeared. Debounced.
    public func devicesDidChange() {
        guard isStarted, !isAsleep else { return }
        schedule(after: Self.hotPlugDebounce) { $0.rescan() }
    }

    /// Call on `NSWorkspace.willSleepNotification`.
    public func systemWillSleep() {
        guard isStarted else { return }
        TouchCoreLog.devices.info("System will sleep; stopping devices")
        pendingWork?.cancel()
        pendingWork = nil
        isAsleep = true
        provider.stopAll()
        running.removeAll()
        markRunning()
    }

    /// Call on `NSWorkspace.didWakeNotification`. Restarts every device after a delay,
    /// because devices often stop delivering frames after sleep.
    public func systemDidWake() {
        guard isStarted else { return }
        TouchCoreLog.devices.info("System did wake; restarting devices shortly")
        isAsleep = false
        schedule(after: Self.wakeDelay) { $0.restartAll() }
    }

    /// Records that the user is clearly using the trackpad right now (the event tap saw a
    /// scroll or gesture event). Restarts silent devices (docs/03 §5) and returns their IDs.
    @discardableResult
    public func noteTrackpadActivity(now: ContinuousClock.Instant = .now) -> [UInt64] {
        guard isStarted, !isAsleep else { return [] }
        let silent = watchdog.devicesToRestart(
            runningSince: running,
            lastFrameAt: { [hub] in hub.lastFrameAt(device: $0) },
            now: now
        )
        for id in silent {
            TouchCoreLog.devices.notice("Watchdog: device \(id, privacy: .public) is silent; restarting it")
            provider.stop(deviceID: id)
            if provider.start(deviceID: id, sink: hub) {
                running[id] = now
            } else {
                running[id] = nil
            }
        }
        if !silent.isEmpty { markRunning() }
        return silent
    }

    /// Waits until the pending debounced or delayed work finished. For tests.
    public func waitForPendingWork() async {
        await pendingWork?.value
    }

    // MARK: - Internals

    private func schedule(after delay: Duration, _ work: @escaping @MainActor (DeviceManager) -> Void) {
        pendingWork?.cancel()
        let sleep = self.sleep
        pendingWork = Task { @MainActor [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return  // cancelled by a newer request
            }
            guard !Task.isCancelled, let self else { return }
            work(self)
        }
    }

    /// Re-enumerates, stops removed and disabled devices, and starts new ones.
    func rescan() {
        guard isStarted, !isAsleep else { return }
        let found = provider.enumerateDevices()
        let foundIDs = Set(found.map(\.id))
        for id in running.keys where !foundIDs.contains(id) || disabledDeviceIDs.contains(id) {
            TouchCoreLog.devices.info("Stopping device \(id, privacy: .public)")
            provider.stop(deviceID: id)
            running[id] = nil
        }
        for device in found where running[device.id] == nil && !disabledDeviceIDs.contains(device.id) {
            TouchCoreLog.devices.info("Starting device \(device.id, privacy: .public)")
            if provider.start(deviceID: device.id, sink: hub) {
                running[device.id] = .now
            }
        }
        devices = Self.describe(found, disabled: disabledDeviceIDs)
        markRunning()
    }

    private func restartAll() {
        guard isStarted, !isAsleep else { return }
        provider.stopAll()
        running.removeAll()
        rescan()
    }

    private func bridgeDidFail(_ reason: String) {
        TouchCoreLog.devices.error("Bridge disabled itself: \(reason, privacy: .public)")
        pendingWork?.cancel()
        provider.stopAll()
        running.removeAll()
        isStarted = false
        markRunning()
        status = .unavailable(reason)
    }

    private func markRunning() {
        for index in devices.indices {
            devices[index].isRunning = running[devices[index].id] != nil
        }
        guard isStarted else { return }
        status = devices.isEmpty ? .noDevices : .running
    }

    /// Builds display descriptions: "Built-in Trackpad", "Magic Trackpad", "Magic Trackpad 2"…
    static func describe(_ found: [BridgeDevice], disabled: Set<UInt64>) -> [DeviceInfo] {
        var externalCount = 0
        let sorted = found.sorted { lhs, rhs in
            lhs.isBuiltIn != rhs.isBuiltIn ? lhs.isBuiltIn : lhs.id < rhs.id
        }
        return sorted.map { device in
            let name: String
            if device.isBuiltIn {
                name = "Built-in Trackpad"
            } else {
                externalCount += 1
                name = externalCount == 1 ? "Magic Trackpad" : "Magic Trackpad \(externalCount)"
            }
            return DeviceInfo(
                id: device.id,
                name: name,
                isBuiltIn: device.isBuiltIn,
                surfaceSizeMM: device.surfaceSizeMM,
                enabled: !disabled.contains(device.id)
            )
        }
    }
}

/// Decides which devices to restart because they stopped delivering frames (docs/03 §5).
///
/// The check only runs when something reports trackpad activity, so it costs nothing while
/// idle. A device is restarted when it has been running for at least ``silenceThreshold``
/// and delivered no frame in that time, **and** no other running device delivered one
/// either. The event tap cannot tell which trackpad produced a scroll, so a recent frame on
/// any device explains the activity.
public struct DeviceWatchdog: Sendable {
    /// How long a device may stay silent while the user uses the trackpad.
    public var silenceThreshold: Duration = .seconds(10)

    /// Creates a watchdog.
    public init(silenceThreshold: Duration = .seconds(10)) {
        self.silenceThreshold = silenceThreshold
    }

    /// The devices to restart.
    ///
    /// - Parameters:
    ///   - runningSince: Running devices and when each was (re)started.
    ///   - lastFrameAt: When the newest frame of a device arrived.
    ///   - now: The current time.
    public func devicesToRestart(
        runningSince: [UInt64: ContinuousClock.Instant],
        lastFrameAt: (UInt64) -> ContinuousClock.Instant?,
        now: ContinuousClock.Instant
    ) -> [UInt64] {
        var silent: [UInt64] = []
        for (id, startedAt) in runningSince {
            let lastSign = max(startedAt, lastFrameAt(id) ?? startedAt)
            if lastSign.duration(to: now) < silenceThreshold {
                return []  // this device is alive, so it explains the activity
            }
            silent.append(id)
        }
        return silent.sorted()
    }
}
