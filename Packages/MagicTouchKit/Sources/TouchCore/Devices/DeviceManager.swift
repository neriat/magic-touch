import Observation

/// Owns the multitouch devices: enumeration, callback registration, hot-plug, sleep/wake,
/// session changes and the watchdog (docs/03 §5).
///
/// It never stops a device (docs/03 §5.1): every lifecycle event *re-registers* the frame
/// callback (``MultitouchDeviceProvider/detach(deviceID:)`` then
/// ``MultitouchDeviceProvider/attach(deviceID:sink:)``), and the provider starts each device
/// at most once per process.
///
/// The OS notifications live in `SystemIntegration` (`DeviceEventMonitor`), which calls
/// ``devicesDidChange()``, ``systemWillSleep()`` and ``systemDidWake()``. This keeps
/// TouchCore free of AppKit and lets tests drive the logic with a fake provider.
@MainActor
@Observable
public final class DeviceManager: TouchSource {
    /// How long hot-plug notifications are debounced before re-enumerating.
    public static let hotPlugDebounce: Duration = .milliseconds(500)
    /// How long to wait after wake (or a session change) before re-registering the devices.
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
    /// Attached devices and when each was (re-)attached.
    @ObservationIgnored private var attached: [UInt64: ContinuousClock.Instant] = [:]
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

    /// Loads the bridge, enumerates the devices and attaches to them.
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

    /// Stops listening: unregisters every callback. The devices keep running for the system.
    public func stop() {
        pendingWork?.cancel()
        pendingWork = nil
        provider.detachAll()
        attached.removeAll()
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
        TouchCoreLog.devices.info("System will sleep; unregistering device callbacks")
        pendingWork?.cancel()
        pendingWork = nil
        isAsleep = true
        provider.detachAll()
        attached.removeAll()
        markRunning()
    }

    /// Call on `NSWorkspace.didWakeNotification`. Re-enumerates and re-registers every device
    /// after a delay, because devices often stop delivering frames after sleep.
    public func systemDidWake() {
        guard isStarted else { return }
        TouchCoreLog.devices.info("System did wake; re-registering devices shortly")
        isAsleep = false
        schedule(after: Self.wakeDelay) { $0.reattachAll() }
    }

    /// Call when the user's session becomes active again (fast user switching) or the screen
    /// unlocks. Re-enumerates and re-registers every device after a short delay.
    public func sessionDidResume() {
        guard isStarted, !isAsleep else { return }
        TouchCoreLog.devices.info("Session resumed; re-registering devices shortly")
        schedule(after: Self.wakeDelay) { $0.reattachAll() }
    }

    /// Records that the user is clearly using the trackpad right now (the event tap saw a
    /// scroll or gesture event). Re-registers silent devices (docs/03 §5) and returns their IDs.
    @discardableResult
    public func noteTrackpadActivity(now: ContinuousClock.Instant = .now) -> [UInt64] {
        guard isStarted, !isAsleep else { return [] }
        let silent = watchdog.devicesToRestart(
            runningSince: attached,
            lastFrameAt: { [hub] in hub.lastFrameAt(device: $0) },
            now: now
        )
        for id in silent {
            TouchCoreLog.devices.notice("Watchdog: device \(id, privacy: .public) is silent; re-registering it")
            provider.detach(deviceID: id)
            if provider.attach(deviceID: id, sink: hub) {
                attached[id] = now
            } else {
                attached[id] = nil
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

    /// Re-enumerates, detaches removed and disabled devices, and attaches new ones.
    func rescan() {
        guard isStarted, !isAsleep else { return }
        let found = provider.enumerateDevices()
        let foundIDs = Set(found.map(\.id))
        for id in attached.keys where !foundIDs.contains(id) || disabledDeviceIDs.contains(id) {
            TouchCoreLog.devices.info("Detaching device \(id, privacy: .public)")
            provider.detach(deviceID: id)
            attached[id] = nil
        }
        for device in found where attached[device.id] == nil && !disabledDeviceIDs.contains(device.id) {
            TouchCoreLog.devices.info("Attaching device \(device.id, privacy: .public)")
            if provider.attach(deviceID: device.id, sink: hub) {
                attached[device.id] = .now
            }
        }
        devices = Self.describe(found, disabled: disabledDeviceIDs)
        markRunning()
    }

    /// Unregisters every callback, re-enumerates and registers again. Never stops a device.
    private func reattachAll() {
        guard isStarted, !isAsleep else { return }
        provider.detachAll()
        attached.removeAll()
        rescan()
    }

    private func bridgeDidFail(_ reason: String) {
        TouchCoreLog.devices.error("Bridge disabled itself: \(reason, privacy: .public)")
        pendingWork?.cancel()
        provider.detachAll()
        attached.removeAll()
        isStarted = false
        markRunning()
        status = .unavailable(reason)
    }

    private func markRunning() {
        for index in devices.indices {
            devices[index].isRunning = attached[devices[index].id] != nil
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

/// Decides which devices to re-register because they stopped delivering frames (docs/03 §5).
///
/// The check only runs when something reports trackpad activity, so it costs nothing while
/// idle. A device is re-registered when it has been running for at least ``silenceThreshold``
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
