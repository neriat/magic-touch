import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchCore
import TouchScript

@Suite("GestureEngine actor")
struct EngineActorTests {
    private func ruleSet(_ rules: [Rule]) -> CompiledRuleSet {
        CompiledRuleSet(config: MagicTouchConfig(profiles: [Harness.defaultProfile], rules: rules))
    }

    /// Waits for the first gesture on `outputs`, or returns nil after `timeout`.
    private func firstGesture(_ outputs: AsyncStream<EngineOutput>, timeout: Duration = .seconds(3)) async
        -> GestureEvent?
    {
        await withTaskGroup(of: GestureEvent?.self) { group in
            group.addTask {
                for await output in outputs {
                    if case .gesture(let event) = output { return event }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @Test func consumesAFrameStreamAndPublishesOutputs() async {
        let engine = GestureEngine()
        await engine.update(ruleSet: ruleSet([Harness.rule("tap", fingers: 3, gesture: .tap)]))
        let (frames, continuation) = AsyncStream.makeStream(of: TouchFrame.self)
        await engine.start(frames: frames)
        // Timestamps in the MultitouchSupport timebase, which differs from the engine clock.
        for frame in TouchScript(startTime: 5_000).tap(fingers: 3, at: (0.5, 0.5)).frames() {
            continuation.yield(frame)
        }
        let event = await firstGesture(engine.outputs)
        #expect(event?.ruleName == "tap")
        #expect(engine.claimState.load().suppressClicks == false)
        continuation.finish()
        await engine.stop()
    }

    @Test func ticksItselfWhileActive() async {
        let clock = ManualClock(start: 0)
        let engine = GestureEngine(clock: clock)
        await engine.update(
            ruleSet: ruleSet([
                Harness.rule("tap", fingers: 2, gesture: .tap), Harness.rule("double", fingers: 2, gesture: .doubleTap),
            ]))
        await engine.update(context: EngineContext(devices: [1: DeviceTraits()]))
        for frame in TouchScript(startTime: 10).tap(fingers: 2, at: (0.5, 0.5)).frames() {
            clock.set(frame.timestamp - 10)
            let produced = await engine.process(frame)
            #expect(!produced.contains { if case .gesture = $0 { true } else { false } })  // deferred
        }
        #expect(await engine.isActive)
        // No more frames: only the tick loop can release the deferred tap.
        let pending = Task { await firstGesture(engine.outputs) }
        clock.advance(by: 0.4)
        let event = await pending.value
        #expect(event?.ruleName == "tap")
        await engine.stop()
    }

    @Test func timerLoopStopsWhenIdle() async throws {
        let engine = GestureEngine()
        await engine.update(ruleSet: ruleSet([Harness.rule("tap", fingers: 1, gesture: .tap)]))
        let start = ProcessInfo.processInfo.systemUptime
        for frame in TouchScript(startTime: start).tap(fingers: 1, at: (0.5, 0.5)).frames() {
            await engine.process(frame)
        }
        #expect(await engine.isActive)  // the claim clears 150 ms after the tap
        try await Task.sleep(for: .milliseconds(400))
        #expect(await engine.isActive == false)
        #expect(engine.claimState.load().claimed == false)
        let now = await engine.now
        #expect(now > start)
    }

    @Test func ruleSetChangeMidSessionIgnoresTheRestOfIt() async {
        let engine = GestureEngine(clock: ManualClock(), autoTick: false)
        await engine.update(ruleSet: ruleSet([Harness.rule("tap", fingers: 2, gesture: .tap)]))
        let frames = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).frames()
        await engine.process(frames[0])
        await engine.update(ruleSet: ruleSet([Harness.rule("other", fingers: 2, gesture: .tap)]))
        var events: [GestureEvent] = []
        for frame in frames.dropFirst() {
            for case .gesture(let event) in await engine.process(frame) { events.append(event) }
        }
        #expect(events.isEmpty)
        for case .gesture(let event) in await engine.tick(now: 200) { events.append(event) }
        for frame in TouchScript(startTime: 300).tap(fingers: 2, at: (0.5, 0.5)).frames() {
            for case .gesture(let event) in await engine.process(frame) { events.append(event) }
        }
        #expect(events.map(\.ruleName) == ["other"])
    }
}
