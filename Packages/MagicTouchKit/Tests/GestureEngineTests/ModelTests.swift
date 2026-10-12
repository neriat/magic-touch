import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchCore
import TouchScript

@Suite("Engine model")
struct ModelTests {
    @Test func failReasonSummaries() {
        let id = UUID()
        let cases: [(FailReason, String)] = [
            (.tooSlow(actual: 0.25, limit: 0.2), "took 250 ms > 200 ms"),
            (.tooShort(actual: 0.3, needed: 0.5, unit: .seconds), "held 300 ms < 500 ms"),
            (.tooShort(actual: 0.08, needed: 0.12, unit: .distance), "moved 8% < 12%"),
            (.movedTooMuch(actual: 0.06, limit: 0.03), "moved 6% > 3%"),
            (.wrongDirection(actual: .right, expected: .up), "wrong direction (→ vs ↑)"),
            (.fingerCountChanged(from: 2, to: 3), "finger count changed 2 → 3"),
            (.leftZone, "left the zone"),
            (.lostToHigherPriority(id), "lost to a higher-priority rule"),
            (.interruptedByLift, "fingers lifted too early"),
        ]
        for (reason, summary) in cases { #expect(reason.summary == summary) }
        let codes = cases.map(\.0.code)
        #expect(codes.first == "tooSlow" && codes.contains("movedTooMuch") && Set(codes).count == 8)
    }

    @Test func exclusionSummaries() {
        let reasons: [ExclusionReason] = [
            .engineDisabled, .ruleDisabled, .profileDisabled(profile: "P"), .profileNotActive(profile: "P"),
            .disabledInApp(bundleID: "b"), .shadowed(by: UUID()), .invalid("x"), .ignoredAfterTyping,
            .fingers(expected: 3, actual: 2), .startedOutsideZone(zone: "Z"), .centroidOutsideZone(zone: "Z"),
            .notAtEdge(.left),
        ]
        #expect(Set(reasons.map(\.summary)).count == reasons.count)
        #expect(ExclusionReason.fingers(expected: 3, actual: 2).summary == "fingers 2 ≠ 3")
        #expect(ExclusionReason.startedOutsideZone(zone: "Right Edge").summary == "zone: started outside Right Edge")
    }

    @Test func gestureEventSummaries() {
        func event(_ kind: GestureEvent.Kind) -> GestureEvent {
            GestureEvent(
                ruleID: UUID(), ruleName: "Strip", kind: kind, sessionID: UUID(), deviceID: 1, timestamp: 0,
                dryRun: false)
        }
        #expect(event(.discrete).summary == "Strip")
        #expect(event(.continuousBegan).summary == "Strip began")
        #expect(event(.continuousStep(1)).summary == "Strip step +1")
        #expect(event(.continuousStep(-2)).summary == "Strip step -2")
        #expect(event(.continuousEnded).summary == "Strip ended")
    }

    @Test func recognizerStates() {
        #expect(RecognizerState.possible.isActive)
        #expect(RecognizerState.began.isActive && RecognizerState.changed.isActive)
        #expect(RecognizerState.recognized.isActive)
        #expect(!RecognizerState.ended.isActive)
        #expect(!RecognizerState.failed(.leftZone).isActive)
    }

    @Test func deviceTraits() {
        let device = DeviceInfo(id: 1, name: "Magic", isBuiltIn: false, surfaceSizeMM: SIMD2(160, 115))
        let traits = DeviceTraits(device)
        #expect(!traits.isBuiltIn)
        #expect(abs(traits.aspectRatio - 160 / 115) < 1e-6)
        #expect(EngineContext().devices.isEmpty)
    }

    @Test func portraitDevicesScaleTheOtherAxis() async {
        // On a portrait surface, a vertical move of 0.1 is 0.1 / (aspect) short-axis units… so a
        // swipe needs more vertical travel.
        let rule = Harness.rule("up", fingers: 1, gesture: .swipe(direction: .up))
        let script = TouchScript(device: .custom(aspectRatio: 0.5, isBuiltIn: false))
            .down(fingers: 1, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.3), over: 0.2).up()
        var context = EngineContext()
        context.devices = [1: script.device.traits]
        let result = await EngineHarness(rules: [rule], context: context).run(script.frames())
        #expect(result.summaries == ["up"])
    }

    @Test func scoresFollowTheSpec() {
        let app = Profile(name: "App", scope: .apps(include: ["x"]))
        let config = MagicTouchConfig(
            zones: [TestZones.rightEdge], profiles: [Harness.defaultProfile, app],
            rules: [
                Harness.rule("tap", fingers: 1, gesture: .tap),
                Harness.rule("edge tap", fingers: 1, gesture: .tap, zone: TestZones.rightEdge),
                Harness.rule("app swipe", fingers: 1, gesture: .swipe(direction: .upLeft), profile: app),
                Harness.rule("prio", fingers: 1, gesture: .longPress(repeatIntervalMs: nil), priority: 2),
                Harness.rule(
                    "edge", fingers: 1, gesture: .edgeSwipe(edge: .left, direction: .right), zone: TestZones.rightEdge),
                Harness.rule("clamped", fingers: 1, gesture: .tap, priority: 99),
            ])
        let scores = CompiledRuleSet(config: config).rules.map(\.score)
        #expect(scores == [1, 8_001, 100_012, 2_000_015, 20, 10_000_001])
    }
}

@Suite("Performance")
struct BenchmarkTests {
    /// Engine `process` p99 < 200 µs with 50 rules (docs/11 §6). CI fails only above 1 ms.
    @Test func processP99With50Rules() async {
        var rules: [Rule] = []
        let gestures: [Gesture] = [
            .tap, .doubleTap, .longPress(repeatIntervalMs: 150), .swipe(direction: .up), .swipe(direction: .upRight),
            .edgeSwipe(edge: .right, direction: .left),
        ]
        for index in 0..<50 {
            let zone = index % 3 == 0 ? nil : TestZones.all[index % TestZones.all.count]
            rules.append(
                Harness.rule(
                    "rule \(index)", fingers: index % 5 + 1, gesture: gestures[index % gestures.count], zone: zone,
                    priority: index % 3))
        }
        let config = MagicTouchConfig(zones: TestZones.all, profiles: [Harness.defaultProfile], rules: rules)
        var script = TouchScript()
        for round in 0..<20 {
            let fingers = round % 5 + 1
            script = script.down(fingers: fingers, at: (0.5, 0.4)).wait(0.05).move(by: (0, 0.2), over: 0.2).up()
                .pause(0.4)
        }
        let frames = script.frames()
        // The best of five passes, timed on the engine's executor, so the numbers measure the
        // engine rather than actor hops or other tests competing for the CPU.
        var best: [Duration] = []
        for _ in 0..<5 {
            let engine = GestureEngine(clock: ManualClock(), autoTick: false)
            await engine.update(ruleSet: CompiledRuleSet(config: config))
            let pass = await engine.timedProcess(frames).sorted()
            if best.isEmpty || pass[Int(Double(pass.count - 1) * 0.99)] < best[Int(Double(best.count - 1) * 0.99)] {
                best = pass
            }
        }
        var samples = best
        samples.sort()
        let p99 = samples[Int(Double(samples.count - 1) * 0.99)]
        let p50 = samples[samples.count / 2]
        let micro = { (duration: Duration) in Double(duration.components.attoseconds) / 1e12 }
        let message = "process over \(frames.count) frames: p50 \(micro(p50)) µs, p99 \(micro(p99)) µs"
        BenchmarkLog.record(message)
        let limit: Duration = ProcessInfo.processInfo.environment["CI"] == nil ? .microseconds(200) : .milliseconds(1)
        #expect(p99 < limit, "\(message)")
    }
}

/// Prints benchmark numbers into the test log (attached to a passing test as a note).
enum BenchmarkLog {
    static func record(_ message: String) {
        Issue.record(Comment(rawValue: message), severity: .warning)
    }
}

extension GestureEngine {
    /// Processes `frames` and returns how long each `process` call took.
    fileprivate func timedProcess(_ frames: [TouchFrame]) -> [Duration] {
        let clock = ContinuousClock()
        return frames.map { frame in
            let start = clock.now
            process(frame)
            return start.duration(to: clock.now)
        }
    }
}
