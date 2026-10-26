import ConfigModel
import Dispatch
import Foundation
import TouchCore
import os

/// The gesture engine (docs/04 §10): sessions, recognizers, the arbiter and claim state.
///
/// An actor on a dedicated serial dispatch queue (QoS `.userInteractive`), so frame processing
/// never competes with the main thread or the cooperative pool. Pure logic without AppKit, and
/// deterministic given the frames, ticks, rules and context.
public actor GestureEngine {
    /// How often timers tick while a session, deferral or claim is active.
    public static let tickInterval: Duration = .milliseconds(16)

    private let queue: DispatchSerialQueue
    private let clock: any EngineClock
    private let autoTick: Bool
    private var core: EngineCore
    private let continuation: AsyncStream<EngineOutput>.Continuation
    private var frameTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    /// `frame.timestamp - clock.now` at the latest frame. Aligns ticks with the frame timebase.
    private var timeOffset: Double = 0
    /// The keyboard tap's last key press (uptime seconds), for "ignore after typing".
    private let keyActivity: KeyActivityCell?
    /// The event tap's presses and releases (uptime seconds), for click gestures (docs/04 §14).
    private var buttonActivity: ButtonActivityReader?

    /// Runs the actor on ``queue``.
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Every gesture, snapshot and diagnostic. Buffers the newest 1,024 outputs.
    public nonisolated let outputs: AsyncStream<EngineOutput>
    /// What the event tap should suppress. Readable from any thread.
    public nonisolated let claimState: ClaimStateCell

    /// Creates an engine.
    ///
    /// - Parameters:
    ///   - clock: The time source for ticks.
    ///   - executorQueue: The serial queue the actor runs on.
    ///   - autoTick: Whether the engine ticks itself every 16 ms while active. Tests turn this
    ///     off and call ``tick(now:)`` themselves.
    ///   - claimState: Where the engine publishes its claim; a new cell by default.
    ///   - keyActivity: The keyboard tap's last key press (docs/09 §5). Read at every frame and
    ///     converted to the frame timebase; requires a clock in uptime seconds (the default).
    ///   - buttonActivity: The event tap's physical presses and releases (docs/04 §14). Read at
    ///     every frame and tick and converted to the frame timebase like `keyActivity`.
    public init(
        clock: any EngineClock = .monotonic,
        executorQueue: DispatchSerialQueue = DispatchSerialQueue(
            label: "com.magictouch.engine", qos: .userInteractive),
        autoTick: Bool = true, claimState: ClaimStateCell = ClaimStateCell(), keyActivity: KeyActivityCell? = nil,
        buttonActivity: ButtonActivityCell? = nil
    ) {
        self.clock = clock
        self.keyActivity = keyActivity
        self.buttonActivity = buttonActivity.map(ButtonActivityReader.init(cell:))
        self.queue = executorQueue
        self.autoTick = autoTick
        self.claimState = claimState
        core = EngineCore(claimCell: claimState)
        (outputs, continuation) = AsyncStream.makeStream(of: EngineOutput.self, bufferingPolicy: .bufferingNewest(1024))
    }

    deinit {
        continuation.finish()
    }

    /// Consumes `frames` until the stream ends or ``stop()`` is called.
    public func start(frames: AsyncStream<TouchFrame>) {
        frameTask?.cancel()
        frameTask = Task {
            for await frame in frames {
                guard !Task.isCancelled else { break }
                self.process(frame)
            }
        }
    }

    /// Stops consuming frames and ticking.
    public func stop() {
        frameTask?.cancel()
        frameTask = nil
        tickTask?.cancel()
        tickTask = nil
    }

    /// Replaces the rules (precompiled).
    public func update(ruleSet: CompiledRuleSet) {
        let (rules, skipped) = (ruleSet.rules.count, ruleSet.invalid.count)
        EngineLog.engine.info("Rules updated: \(rules, privacy: .public) active, \(skipped, privacy: .public) skipped")
        core.update(ruleSet: ruleSet)
    }

    /// Replaces the context: frontmost app, switches, dry run and devices.
    public func update(context: EngineContext) {
        core.update(context: context)
    }

    /// Processes one frame synchronously and returns what it produced (the outputs are also
    /// published on ``outputs``). Used by the frame stream, tests and replay.
    @discardableResult
    public func process(_ frame: TouchFrame) -> [EngineOutput] {
        timeOffset = frame.timestamp - clock.now
        if let typed = keyActivity?.lastKeyDown { core.noteKeyDown(typed + timeOffset) }
        drainButtons()
        core.process(frame)
        return publish()
    }

    /// Processes a physical press or release (frame timebase) and returns what it produced.
    /// Used by tests, `mtctl simulate` and replay; the live app reads the event tap's
    /// ``ButtonActivityCell`` instead.
    @discardableResult
    public func process(_ button: ButtonEvent) -> [EngineOutput] {
        core.process(button)
        return publish()
    }

    /// Feeds the presses and releases the event tap recorded since the last read.
    private func drainButtons() {
        guard var reader = buttonActivity else { return }
        let events = reader.drain()
        buttonActivity = reader
        for var event in events {
            event.timestamp += timeOffset
            core.process(event)
        }
    }

    /// Processes `frames` like ``process(_:)``, ticking every `tickInterval` seconds between
    /// them, and returns how long each `process` call took on the engine's queue (`mtctl bench`,
    /// docs/11 §6). The ticks are not timed.
    public func measureProcessing(_ frames: [TouchFrame], tickInterval: Double = 0.016) -> [Duration] {
        let stopwatch = ContinuousClock()
        var durations: [Duration] = []
        durations.reserveCapacity(frames.count)
        var last: Double?
        for frame in frames {
            if let last {
                var time = last + tickInterval
                while time < frame.timestamp - 1e-9 {
                    tick(now: time)
                    time += tickInterval
                }
            }
            let start = stopwatch.now
            process(frame)
            durations.append(stopwatch.now - start)
            last = frame.timestamp
        }
        return durations
    }

    /// Drops every session and pending tap without firing anything and clears the claim
    /// (sleep, fast user switching, screen lock; docs/09 §6).
    public func reset() {
        core.reset()
        tickTask?.cancel()
        tickTask = nil
    }

    /// Advances timers to `now` (frame timebase) and returns what it produced.
    @discardableResult
    public func tick(now: Double) -> [EngineOutput] {
        drainButtons()
        core.tick(now: now)
        return publish()
    }

    /// The current time in the frame timebase.
    public var now: Double { clock.now + timeOffset }

    /// Whether the engine has a session, deferral or claim that needs ticks.
    public var isActive: Bool { core.needsTicks }

    private func publish() -> [EngineOutput] {
        let produced = core.drainOutputs()
        for output in produced { continuation.yield(output) }
        if autoTick && tickTask == nil && core.needsTicks {
            tickTask = Task { await self.runTicks() }
        }
        return produced
    }

    /// Ticks every 16 ms while there is work, then stops, so the idle engine costs nothing.
    private func runTicks() async {
        while core.needsTicks && !Task.isCancelled {
            try? await Task.sleep(for: Self.tickInterval)
            guard !Task.isCancelled else { break }
            drainButtons()
            core.tick(now: now)
            for output in core.drainOutputs() { continuation.yield(output) }
        }
        tickTask = nil
    }
}

/// Loggers for the engine (subsystem `com.magictouch.app`).
enum EngineLog {
    /// Sessions, recognition and arbitration.
    static let engine = Logger(subsystem: "com.magictouch.app", category: "engine")
}
