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
    public init(
        clock: any EngineClock = .monotonic,
        executorQueue: DispatchSerialQueue = DispatchSerialQueue(
            label: "com.magictouch.engine", qos: .userInteractive),
        autoTick: Bool = true, claimState: ClaimStateCell = ClaimStateCell()
    ) {
        self.clock = clock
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
        core.process(frame)
        return publish()
    }

    /// Advances timers to `now` (frame timebase) and returns what it produced.
    @discardableResult
    public func tick(now: Double) -> [EngineOutput] {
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
