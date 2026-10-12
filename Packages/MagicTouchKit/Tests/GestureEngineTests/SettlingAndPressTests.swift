import ConfigModel
import EngineTestSupport
import GestureEngine
import Testing
import TouchScript

@Suite("Settling")
struct SettlingTests {
    @Test func staggeredFortyMillisecondsCountsAsThree() async {
        let rules = [
            Harness.rule("3 hold", fingers: 3, gesture: .longPress(repeatIntervalMs: nil)),
            Harness.rule("2 hold", fingers: 2, gesture: .longPress(repeatIntervalMs: nil)),
            Harness.rule("1 hold", fingers: 1, gesture: .longPress(repeatIntervalMs: nil)),
        ]
        let script = TouchScript().stagger(ms: 40).down(fingers: 3, at: (0.5, 0.5)).wait(0.6).up()
        let result = await run(script, rules: rules)
        #expect(result.summaries == ["3 hold"])
        let settled = result.snapshots.map(\.fingerCount).filter { $0 > 0 }
        #expect(Set(settled) == [3])
        #expect(result.failures(of: "2 hold").isEmpty)
        #expect(result.failures(of: "1 hold").isEmpty)
    }

    @Test func staggeredOneHundredTwentyMillisecondsChangesTheCount() async {
        let rules = [Harness.rule("2 hold", fingers: 2, gesture: .longPress(repeatIntervalMs: nil))]
        let script = TouchScript().stagger(ms: 120).down(fingers: 3, at: (0.5, 0.5)).wait(0.6).up()
        let result = await run(script, rules: rules)
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "2 hold") == [.fingerCountChanged(from: 2, to: 3)])
    }

    @Test func liftingFailsAPossibleNonTapCandidate() async {
        let rules = [Harness.rule("3 hold", fingers: 3, gesture: .longPress(repeatIntervalMs: nil))]
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.15).lift(count: 1).wait(0.6).up()
        let result = await run(script, rules: rules)
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "3 hold") == [.fingerCountChanged(from: 3, to: 2)])
    }
}

@Suite("Double-tap")
struct DoubleTapTests {
    let tap = Harness.rule("tap", fingers: 2, gesture: .tap)
    let doubleTap = Harness.rule("double", fingers: 2, gesture: .doubleTap)

    @Test func recognized() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).pause(0.1).tap(fingers: 2, at: (0.52, 0.5))
        let result = await run(script, rules: [doubleTap])
        #expect(result.summaries == ["double"])
    }

    @Test func secondTapTooLateGivesASingleTap() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).pause(0.5).tap(fingers: 2, at: (0.5, 0.5))
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["tap", "tap"])
        let deferrals = result.diagnosticKinds.filter {
            if case .deferred = $0 { true } else { false }
        }
        #expect(deferrals.count == 2)
    }

    @Test func singleTapIsDeferredAndDropped() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).pause(0.1).tap(fingers: 2, at: (0.5, 0.5))
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["double"])
        #expect(
            result.diagnosticKinds.contains(.deferralCancelled(ruleID: tap.id, ruleName: "tap")))
    }

    @Test func singleTapFiresAfterTheInterval() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5))
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["tap"])
        let liftTime = script.frames().last?.timestamp ?? 0
        let fired = result.events.first?.timestamp ?? 0
        #expect(fired >= liftTime + 0.28)
        #expect(result.lastCandidates()["tap"]?.isWaiting == true)
    }

    @Test func secondTapFarAwayStartsANewPair() async {
        let script = TouchScript().tap(fingers: 2, at: (0.2, 0.5)).pause(0.1).tap(fingers: 2, at: (0.8, 0.5))
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["tap", "tap"])
    }

    @Test func secondSessionMovingReleasesTheTap() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).pause(0.1)
            .down(fingers: 2, at: (0.5, 0.5)).move(by: (0.2, 0), over: 0.1).up()
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["tap"])
        #expect(result.failures(of: "double").contains { if case .movedTooMuch = $0 { true } else { false } })
    }

    @Test func secondSessionWithOtherFingersLetsTheTapExpire() async {
        let script = TouchScript().tap(fingers: 2, at: (0.5, 0.5)).pause(0.05).tap(fingers: 3, at: (0.5, 0.5))
        let result = await run(script, rules: [tap, doubleTap])
        #expect(result.summaries == ["tap"])
    }
}

@Suite("Long-press")
struct LongPressTests {
    let rule = Harness.rule("hold", fingers: 1, gesture: .longPress(repeatIntervalMs: nil))

    @Test func recognizedAtHalfASecond() async {
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5)).wait(0.8).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["hold"])
        let start = script.frames().first?.timestamp ?? 0
        let fired = result.events.first?.timestamp ?? 0
        #expect(fired - start >= 0.5 && fired - start < 0.53)
        #expect(result.claimed("hold"))
    }

    @Test func recognizedByTicksBetweenSparseFrames() async {
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5))
            .pause(0.2).wait(0.01).pause(0.2).wait(0.01).pause(0.2).wait(0.01).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["hold"])
        let start = script.frames().first?.timestamp ?? 0
        let fired = result.events.first?.timestamp ?? 0
        #expect(abs(fired - start - 0.5) < 0.02)
    }

    @Test func sessionTimeoutEndsAHeldPress() async {
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5)).wait(0.1)
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)  // no frame for 250 ms ends the session before 500 ms
        #expect(result.failures(of: "hold").first.map { if case .tooShort = $0 { true } else { false } } == true)
        #expect(result.diagnosticKinds.contains { if case .sessionEnded(_, _, true) = $0 { true } else { false } })
    }

    @Test func movementCancels() async {
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5)).move(by: (0.1, 0), over: 0.2).wait(0.5).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "hold").first.map { if case .movedTooMuch = $0 { true } else { false } } == true)
    }

    @Test func liftingEarlyFails() async {
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5)).wait(0.3).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        let failure = result.failures(of: "hold").first
        #expect(failure?.summary.hasPrefix("held ") == true)
    }

    @Test func repeatIntervalFiresNTimes() async {
        let repeating = Harness.rule("repeat", fingers: 1, gesture: .longPress(repeatIntervalMs: 150))
        // 0.5 s, then repeats at 0.65, 0.80 and 0.95 s.
        let script = TouchScript().down(fingers: 1, at: (0.5, 0.5)).wait(1.0).up()
        let result = await run(script, rules: [repeating])
        #expect(result.summaries == Array(repeating: "repeat", count: 4))
        #expect(result.snapshots.last?.candidates.first?.fireCount == 4)
    }
}
