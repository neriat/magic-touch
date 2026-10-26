import CMultitouch
import ConfigModel
import ConfigStore
import CoreGraphics
import Foundation
import GestureEngine
import MTSBridge
import Synchronization
import SystemIntegration
import TouchCore
import TouchScript

/// `mtctl bench [--rules 50] [--frames 20000] [--json]`: measures the hot paths against the
/// performance budgets of docs/11 §6. Build mtctl with `-c release` for meaningful numbers.
///
/// - `engine`: `GestureEngine.process(frame)` on the engine's queue, with N rules (the Starter
///   Pack plus generated rules), over a mix of simulated gestures.
/// - `mtCallback`: the MultitouchSupport callback body: `MTTouchConverter.convert` plus
///   `FrameHub.receive` with one subscriber.
/// - `eventTap`: the event tap callback body (`EventSuppressor`) on scroll, momentum, gesture
///   and click events, with the claim alternating.
enum BenchCommand {
    /// A budget line: the p99 must stay under `budgetMicros`.
    struct Result {
        var id: String
        var title: String
        var samples: Int
        var p50: Double
        var p99: Double
        var max: Double
        var budgetMicros: Double

        var withinBudget: Bool { p99 < budgetMicros }

        var json: [String: Any] {
            [
                "id": id, "samples": samples, "p50Us": p50, "p99Us": p99, "maxUs": max, "budgetP99Us": budgetMicros,
                "ok": withinBudget,
            ]
        }
    }

    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["json"], options: ["rules", "frames"], maxPositionals: 0)
        let ruleCount = Int(parsed.value("rules") ?? "50") ?? 50
        let frameCount = Int(parsed.value("frames") ?? "20000") ?? 20_000
        guard ruleCount > 0, frameCount > 0 else { throw CommandFailure("--rules and --frames must be positive") }
        #if DEBUG
            if !parsed.has("json") {
                Console.error("note: this is a Debug build of mtctl; use `swift build -c release` for real numbers")
            }
        #endif
        let results = [
            await engine(rules: ruleCount, frames: frameCount),
            mtCallback(frames: max(frameCount, 50_000)),
            eventTap(events: max(frameCount, 100_000)),
        ]
        if parsed.has("json") {
            Console.json(["bench": results.map(\.json), "rules": ruleCount])
        } else {
            for result in results {
                let mark = result.withinBudget ? "✔" : "✘"
                print(
                    "\(mark) \(result.title): p50 \(format(result.p50)) µs, p99 \(format(result.p99)) µs, "
                        + "max \(format(result.max)) µs over \(result.samples) samples "
                        + "(budget p99 < \(format(result.budgetMicros)) µs)")
            }
        }
        return results.allSatisfy(\.withinBudget) ? .success : .commandError
    }

    // MARK: Engine

    /// The gestures the engine benchmark plays, round robin.
    static let phrases = [
        "3-finger tap", "2-finger double-tap", "4-finger swipe up", "3-finger swipe left", "2-finger slide up 25%",
        "2-finger pinch in", "2-finger rotate cw 45", "tip-tap left", "1-finger long-press",
        "2-finger edge-swipe from right going left", "4-finger swipe down-right", "pinch out",
    ]

    static func engine(rules ruleCount: Int, frames frameCount: Int) async -> Result {
        let config = benchConfig(rules: ruleCount)
        let engine = GestureEngine(autoTick: false)
        await engine.update(ruleSet: CompiledRuleSet(config: config))
        await engine.update(context: EngineContext(devices: [1: TouchScript.Device.builtIn16.traits]))
        let frames = benchFrames(count: frameCount)
        // Warm up once, then measure.
        _ = await engine.measureProcessing(Array(frames.prefix(500)))
        let shifted = frames.map { frame in
            var frame = frame
            frame.timestamp += (frames.last?.timestamp ?? 0) + 10
            return frame
        }
        let durations = await engine.measureProcessing(shifted)
        return summarize(
            durations, id: "engine", title: "Engine process(frame), \(config.rules.count) rules", budget: 200)
    }

    /// The Starter Pack plus generated rules (every gesture family, 1–5 fingers, some in
    /// zones) up to `count` rules, all in the default profile.
    static func benchConfig(rules count: Int) -> MagicTouchConfig {
        var config = StarterPack.config()
        guard let profile = config.profiles.first?.id else { return config }
        for index in config.rules.indices { config.rules[index].profileID = profile }
        let gestures: [Gesture] =
            [
                .tap, .doubleTap, .longPress(repeatIntervalMs: nil), .click, .doubleClick,
                .longClick(repeatIntervalMs: nil),
            ]
            + Direction.allCases.map { .swipe(direction: $0) }
            + [
                .slide(axis: .vertical, invert: false), .slide(axis: .horizontal, invert: false),
                .pinch(direction: .inward, continuous: false), .pinch(direction: .outward, continuous: true),
                .rotate(direction: .clockwise, continuous: false),
                .rotate(direction: .counterClockwise, continuous: true),
                .tipTap(side: .left), .tipTap(side: .right),
                .edgeSwipe(edge: .right, direction: .left), .edgeSwipe(edge: .left, direction: .right),
            ]
        var index = 0
        while config.rules.count < count {
            let gesture = gestures[index % gestures.count]
            let fingers = index / gestures.count % 5 + 1
            let zone = index % 3 == 0 && !config.zones.isEmpty ? config.zones[index % config.zones.count].id : nil
            config.rules.append(
                Rule(
                    name: "Bench \(index)", profileID: profile, priority: index % 4,
                    trigger: Trigger(fingers: fingers, zoneID: zone, gesture: gesture)))
            index += 1
        }
        return config
    }

    /// `count` frames of the bench phrases back to back, 1 s apart.
    static func benchFrames(count: Int) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        var offset = 0.0
        var index = 0
        while frames.count < count {
            let text = phrases[index % phrases.count]
            index += 1
            guard let phrase = try? GesturePhrase(parsing: text) else { continue }
            let script = phrase.script(start: (0.5, 0.5), options: .init(jitter: 0.002)).frames()
            guard let first = script.first?.timestamp, let last = script.last?.timestamp else { continue }
            frames += script.map { frame in
                var frame = frame
                frame.timestamp += offset - first
                return frame
            }
            offset += last - first + 1
        }
        return Array(frames.prefix(count))
    }

    // MARK: MultitouchSupport callback

    static func mtCallback(frames count: Int) -> Result {
        var converter = MTTouchConverter()
        let hub = FrameHub()
        let subscription = hub.frames()
        let lock = Mutex(0)
        var touches = [MTTouch](repeating: MTTouch(), count: 3)
        var durations: [Duration] = []
        durations.reserveCapacity(count)
        let stopwatch = ContinuousClock()
        for frame in 0..<count {
            let phase = frame % 120
            for finger in touches.indices {
                touches[finger].identifier = Int32(finger + 1)
                touches[finger].state = phase == 119 ? MTTouchStateBreakTouch : MTTouchStateTouching
                touches[finger].normalized.position = MTPoint(
                    x: 0.3 + Float(finger) * 0.1 + Float(phase) * 0.002, y: 0.5)
                touches[finger].size = 1
                touches[finger].majorAxis = 8
                touches[finger].minorAxis = 7
            }
            let start = stopwatch.now
            let converted = touches.withUnsafeBufferPointer { buffer in
                lock.withLock { _ in
                    converter.convert(buffer, deviceID: 1, timestamp: Double(frame) / 120, frameNumber: Int32(frame))
                }
            }
            hub.receive(converted)
            durations.append(stopwatch.now - start)
        }
        withExtendedLifetime(subscription) {}
        return summarize(durations, id: "mtCallback", title: "MT callback (convert + FrameHub)", budget: 50)
    }

    // MARK: Event tap callback

    static func eventTap(events count: Int) -> Result {
        let box = ClaimBox()
        let suppressor = EventSuppressor(marker: 0x4D54, claimSource: { box.value.load(ordering: .relaxed) })
        var events: [(CGEventType, CGEvent)] = []
        for phase: Int64 in [1, 2, 2, 4] {
            if let scroll = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 3, wheel2: 0, wheel3: 0)
            {
                scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                events.append((.scrollWheel, scroll))
            }
        }
        if let momentum = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 3, wheel2: 0, wheel3: 0)
        {
            momentum.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
            events.append((.scrollWheel, momentum))
        }
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            if let click = CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left)
            {
                events.append((type, click))
            }
        }
        guard !events.isEmpty else {
            return Result(
                id: "eventTap", title: "Event tap callback", samples: 0, p50: 0, p99: 0, max: 0, budgetMicros: 20)
        }
        var durations: [Duration] = []
        durations.reserveCapacity(count)
        let stopwatch = ContinuousClock()
        let claimed = UInt64(0b1111)
        for index in 0..<count {
            // Claimed for 64 events, then released for 64.
            box.value.store(index / 64 % 2 == 0 ? claimed : 0, ordering: .relaxed)
            let (type, event) = events[index % events.count]
            let start = stopwatch.now
            _ = suppressor.runCallbackBody(type: type, event: event)
            durations.append(stopwatch.now - start)
        }
        return summarize(durations, id: "eventTap", title: "Event tap callback", budget: 20)
    }

    /// Holds the packed claim the bench suppressor reads.
    private final class ClaimBox: Sendable {
        let value = Atomic<UInt64>(0)
    }

    // MARK: Statistics

    static func summarize(_ durations: [Duration], id: String, title: String, budget: Double) -> Result {
        let micros = durations.map { Double($0.components.attoseconds) / 1e12 + Double($0.components.seconds) * 1e6 }
            .sorted()
        func percentile(_ fraction: Double) -> Double {
            guard !micros.isEmpty else { return 0 }
            return micros[min(micros.count - 1, Int((Double(micros.count) * fraction).rounded(.up)) - 1)]
        }
        return Result(
            id: id, title: title, samples: micros.count, p50: percentile(0.5), p99: percentile(0.99),
            max: micros.last ?? 0, budgetMicros: budget)
    }

    static func format(_ micros: Double) -> String {
        String(format: micros < 10 ? "%.2f" : "%.1f", micros)
    }
}
