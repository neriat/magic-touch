import ActionKit
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import MTSBridge
import Observation
import SystemIntegration
import TouchCore
import os

/// Something the runtime did, for the menu bar, the HUD and `mtctl`.
public enum RuntimeEvent: Sendable {
    /// A rule fired and its action ran (or was skipped).
    case triggered(TriggerRecord)
    /// An engine output (only with ``MagicTouchRuntime/Options/emitsEngineOutputs``).
    case engine(EngineOutput)
    /// The config was loaded or reloaded.
    case configLoaded(ConfigUpdate)
    /// Enabled, paused, dry run, issues or devices changed.
    case stateChanged
}

/// The working product without UI (docs/02 §3): config, touch input, engine, actions,
/// permissions, the frontmost app and the activity log. The app and `mtctl` both run it.
@MainActor
@Observable
public final class MagicTouchRuntime {
    // MARK: Components

    /// How the runtime was set up.
    @ObservationIgnored public let options: Options
    /// The config store.
    @ObservationIgnored public let config: ConfigStore
    /// The gesture engine.
    @ObservationIgnored public let engine: GestureEngine
    /// The action dispatcher.
    @ObservationIgnored public let dispatcher: ActionDispatcher
    /// Permissions.
    @ObservationIgnored public let permissions: PermissionCenter
    /// The frontmost app.
    @ObservationIgnored public let frontmost: FrontmostAppObserver
    /// The activity log, recent triggers and issues.
    @ObservationIgnored public let activity: ActivityLog
    /// The touch source (`nil` for manual frames).
    @ObservationIgnored public let touchSource: (any TouchSource)?
    /// The event tap that swallows what claimed sessions own (app only, docs/09 §3).
    @ObservationIgnored public let suppressor: EventSuppressor?
    /// A second claim the event tap honors: the debug simulation's engine publishes here
    /// (docs/13 §9).
    @ObservationIgnored public let debugClaim = ClaimStateCell()
    /// The built-in gestures, read when the config loads (docs/09 §4).
    public internal(set) var systemGestures: [SystemGesture] = []
    /// The conflicts of the active config (docs/04 §9).
    public internal(set) var conflicts: [Conflict] = []
    /// The state of the debug simulation, for the status file.
    public internal(set) var debugSimulation: String?
    /// The device manager (live input only): hot-plug, sleep/wake and the watchdog.
    @ObservationIgnored public let deviceManager: DeviceManager?
    /// The keyboard tap for "ignore after typing" (app only, docs/09 §5).
    @ObservationIgnored public let keyMonitor: KeyActivityMonitor?
    /// The listen-only press tap of `mtctl listen` (``Options/listensForPresses``).
    @ObservationIgnored public let pressMonitor: PressMonitor?
    /// Why the engine is held without the user pausing it: sleep, fast user switching, screen
    /// lock (docs/09 §6).
    public internal(set) var suspensions: Set<Suspension> = []
    /// How many devices the watchdog restarted.
    public internal(set) var watchdogRestarts = 0

    // MARK: State

    /// The global switch.
    public internal(set) var isEnabled = true
    /// Paused until this date.
    public internal(set) var pausedUntil: Date?
    /// Dry run turned on from the menu (the config's `globalDryRun` also applies).
    public internal(set) var menuDryRun = false
    /// The compiled rules the engine runs.
    public internal(set) var ruleSet = CompiledRuleSet.empty
    /// The active config.
    public internal(set) var snapshot: ConfigSnapshot?
    /// The issues (mirrors ``ActivityLog/issues``, observable).
    public internal(set) var issues: [Issue] = []
    /// The recent triggers, newest first (observable).
    public internal(set) var recentTriggers: [TriggerRecord] = []
    /// Whether the first load created the default config (first launch).
    public internal(set) var createdDefaultConfig = false
    /// The last config load error (the previous rules stay active).
    public internal(set) var configError: ConfigLoadError?

    /// Called for every runtime event.
    @ObservationIgnored public var onEvent: ((RuntimeEvent) -> Void)?

    @ObservationIgnored var rulesByID: [UUID: Rule] = [:]
    @ObservationIgnored let manualClock: ManualClock?
    @ObservationIgnored var consumer: Task<Void, Never>?
    @ObservationIgnored var pending: [Task<Void, Never>] = []
    @ObservationIgnored var statusTask: Task<Void, Never>?
    @ObservationIgnored var pauseTask: Task<Void, Never>?
    @ObservationIgnored var statusDirty = true
    @ObservationIgnored var deviceMonitor: DeviceEventMonitor?
    @ObservationIgnored var wakeCheckTask: Task<Void, Never>?
    @ObservationIgnored var lastWatchdogActivity: UInt64 = 0
    @ObservationIgnored var lastProfileKey: String?
    @ObservationIgnored var lastDeviceNames: [String]?
    @ObservationIgnored var started = false
    @ObservationIgnored let startedAt = Date()
    @ObservationIgnored let logger = Logger(subsystem: "com.magictouch.app", category: "runtime")
    @ObservationIgnored var lastCounters = EventSuppressor.Counters()
    @ObservationIgnored var stepTotals: [UUID: Int] = [:]
    @ObservationIgnored var starterDecisions: [StarterPack.Decision] = []

    enum StateKey {
        static let enabled = "MTEnabled"
        static let dryRun = "MTDryRun"
        static let pausedUntil = "MTPausedUntil"
    }

    /// Creates a runtime. Nothing runs until ``start()``.
    public init(options: Options, services: Services? = nil) {
        self.options = options
        let services = services ?? .live()
        let environment = ValidationEnvironment(appExists: { LiveWorkspace.isInstalled($0) })
        config = ConfigStore(
            url: options.configURL, allowsWriting: options.allowsConfigWrites, environment: environment)
        let claimCell = options.claimCell ?? ClaimStateCell()
        let keyCell = KeyActivityCell()
        let buttonCell = ButtonActivityCell()
        keyMonitor = options.suppressesEvents ? KeyActivityMonitor(cell: keyCell, marker: MagicTouchMarker) : nil
        pressMonitor =
            options.listensForPresses && !options.suppressesEvents
            ? PressMonitor(cell: buttonCell, marker: MagicTouchMarker) : nil
        switch options.source {
        case .manual:
            let clock = ManualClock(start: 0)
            manualClock = clock
            engine = GestureEngine(clock: clock, autoTick: false, claimState: claimCell)
            touchSource = nil
            deviceManager = nil
        case .live:
            manualClock = nil
            engine = GestureEngine(claimState: claimCell, keyActivity: keyCell, buttonActivity: buttonCell)
            let manager = DeviceManager(provider: MultitouchBridge.shared)
            touchSource = manager
            deviceManager = manager
        case .touchSource(let source):
            manualClock = nil
            engine = GestureEngine(claimState: claimCell, keyActivity: keyCell, buttonActivity: buttonCell)
            touchSource = source
            deviceManager = nil
        }
        if options.suppressesEvents {
            let debugClaim = debugClaim
            suppressor = EventSuppressor(marker: MagicTouchMarker, buttonActivity: buttonCell) {
                claimCell.loadPacked() | debugClaim.loadPacked()
            }
        } else {
            suppressor = nil
        }
        dispatcher = ActionDispatcher(
            poster: services.poster, workspace: services.workspace, scripts: services.scripts,
            windows: services.windows, system: services.system, permissions: services.permissions)
        permissions = PermissionCenter()
        frontmost = FrontmostAppObserver(override: options.frontmostOverride)
        activity = ActivityLog(fileURL: options.logFileURL)
        restoreState()
        if deviceManager != nil {
            deviceMonitor = DeviceEventMonitor { [weak self] event in self?.handleSystemEvent(event) }
        }
    }

    // MARK: Lifecycle

    /// Loads the config, starts touch input, the engine, config watching and the status file.
    public func start() async {
        guard !started else { return }
        started = true
        config.onUpdate = { [weak self] update in self?.apply(update) }
        let defaultData: (() throws -> Data)? =
            options.allowsConfigWrites
            ? { [weak self] in
                let starter = StarterPack.build(system: SystemGestureReader.read())
                self?.starterDecisions = starter.decisions
                return try ConfigWriter.encode(starter.config)
            }
            : nil
        let update = config.load(defaultData: defaultData)
        createdDefaultConfig = update.createdDefault

        permissions.onChange = { [weak self] _ in self?.permissionsChanged() }
        permissionsChanged()
        startSuppressorIfPossible()
        frontmost.onChange = { [weak self] _ in
            self?.pushContext()
            self?.logProfilesIfChanged()
            self?.statusDirty = true
        }
        frontmost.start()

        await pushContextNow()
        pressMonitor?.start()
        if let touchSource {
            let frames = touchSource.hub.frames()
            await engine.start(frames: frames)
            startConsumer()
            touchSource.start()
            deviceMonitor?.start()
            observeTouchSource()
        }
        if options.watchConfig { config.startWatching() }
        if options.statusFileURL != nil { startStatusWriter() }
        logStartup()
    }

    /// Stops everything.
    public func stop() {
        consumer?.cancel()
        consumer = nil
        statusTask?.cancel()
        statusTask = nil
        pauseTask?.cancel()
        wakeCheckTask?.cancel()
        keyMonitor?.stop()
        pressMonitor?.stop()
        config.stopWatching()
        frontmost.stop()
        deviceMonitor?.stop()
        touchSource?.stop()
        suppressor?.stop()
        let engine = engine
        Task { await engine.stop() }
        writeStatusNow()
    }

    // MARK: Controls

    /// Turns Magic Touch on or off.
    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        options.stateStore?.set(enabled, forKey: StateKey.enabled)
        activity.write("STATE", enabled ? "Enabled" : "Disabled")
        stateChanged()
    }

    /// Turns the menu's dry run on or off.
    public func setDryRun(_ dryRun: Bool) {
        guard dryRun != menuDryRun else { return }
        menuDryRun = dryRun
        options.stateStore?.set(dryRun, forKey: StateKey.dryRun)
        activity.write("STATE", dryRun ? "Dry run on (gestures are logged, actions don't run)" : "Dry run off")
        stateChanged()
    }

    /// Pauses until `date`; `nil` resumes.
    public func pause(until date: Date?) {
        pausedUntil = date.flatMap { $0 > Date() ? $0 : nil }
        options.stateStore?.set(pausedUntil, forKey: StateKey.pausedUntil)
        schedulePauseEnd()
        if let pausedUntil {
            activity.write("STATE", "Paused until \(pausedUntil.formatted(date: .abbreviated, time: .shortened))")
        } else {
            activity.write("STATE", "Resumed")
        }
        stateChanged()
    }

    /// Whether Magic Touch is paused right now.
    public var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }

    /// Whether gestures are recognized without running actions.
    public var isDryRun: Bool { menuDryRun || (snapshot?.config.settings.globalDryRun ?? false) }

    /// Reloads the config file now.
    public func reloadConfig() {
        config.reload(force: true)
    }

    // MARK: Simulation and replay

    /// Runs `frames` through the engine (manual source only), executing actions when
    /// ``Options/execute`` is set. Ticks every 16 ms between frames and for `drain` seconds after
    /// the last one. With `speed` > 0, waits between frames (1 = real time).
    public func play(_ frames: [TouchFrame], drain: Double = 1.0, speed: Double = 0) async {
        await play(inputs: frames.map(EngineInput.frame), drain: drain, speed: speed)
    }

    /// Plays frames and physical presses (docs/04 §14) like ``play(_:drain:speed:)``.
    public func play(inputs: [EngineInput], drain: Double = 1.0, speed: Double = 0) async {
        guard let clock = manualClock else { return }
        let tick = 0.016
        var last: Double?
        for input in inputs {
            if let start = last {
                var time = start + tick
                while time < input.timestamp - 1e-9 {
                    clock.set(time)
                    await handle(await engine.tick(now: time))
                    time += tick
                }
                if speed > 0, input.timestamp > start {
                    try? await Task.sleep(for: .seconds((input.timestamp - start) / speed))
                }
            }
            clock.set(input.timestamp)
            switch input {
            case .frame(let frame): await handle(await engine.process(frame))
            case .button(let event): await handle(await engine.process(event))
            }
            last = input.timestamp
        }
        if let end = last {
            var time = end + tick
            while time <= end + drain {
                clock.set(time)
                await handle(await engine.tick(now: time))
                time += tick
            }
        }
        await waitForPendingActions()
    }

    /// Waits for actions that run in the background (scripts).
    public func waitForPendingActions() async {
        while !pending.isEmpty {
            let tasks = pending
            pending.removeAll()
            for task in tasks { await task.value }
        }
    }

    /// Updates the device traits the engine uses (for simulate/replay with a known device).
    public func setDeviceTraits(_ traits: [UInt64: DeviceTraits]) async {
        manualDeviceTraits = traits
        await pushContextNow()
    }

    @ObservationIgnored var manualDeviceTraits: [UInt64: DeviceTraits] = [:]
}
