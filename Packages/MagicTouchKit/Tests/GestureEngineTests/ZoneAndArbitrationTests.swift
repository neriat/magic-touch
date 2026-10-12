import ConfigModel
import EngineTestSupport
import GestureEngine
import Testing
import TouchScript

@Suite("Zones")
struct ZoneTests {
    let right = TestZones.rightEdge

    @Test func startModeAllowsLeaving() async {
        let rule = Harness.rule("right up", fingers: 2, gesture: .swipe(direction: .up), zone: right, mode: .start)
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.3), spacing: 0.04).wait(0.07)
            .move(by: (-0.06, 0.25), over: 0.2).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["right up"])
    }

    @Test func startModeRejectsAStartOutside() async {
        let rule = Harness.rule("right tap", fingers: 2, gesture: .tap, zone: right)
        let script = TouchScript().tap(fingers: 2, at: (0.78, 0.5), spacing: 0.06)  // one finger at x = 0.75
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.lastExclusions()["right tap"] == .startedOutsideZone(zone: "Right Edge"))
    }

    @Test func stayModeFailsWhenLeaving() async {
        let rule = Harness.rule(
            "right hold", fingers: 1, gesture: .longPress(repeatIntervalMs: nil), zone: right, mode: .stay,
            thresholds: overrides { $0.tapMaxMovement = 0.5 })
        let script = TouchScript().down(fingers: 1, at: (0.85, 0.5)).wait(0.1).move(by: (-0.1, 0), over: 0.1)
            .wait(0.5).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "right hold") == [.leftZone])
        let inside = await run(TouchScript().down(fingers: 1, at: (0.85, 0.5)).wait(0.6).up(), rules: [rule])
        #expect(inside.summaries == ["right hold"])
    }

    @Test func centroidMode() async {
        let rule = Harness.rule("center 3", fingers: 3, gesture: .tap, zone: TestZones.center, mode: .centroid)
        // The outer fingers start outside the Center zone, but the centroid is inside.
        let wide = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5), spacing: 0.2), rules: [rule])
        #expect(wide.summaries == ["center 3"])
        let off = await run(TouchScript().tap(fingers: 3, at: (0.85, 0.5), spacing: 0.05), rules: [rule])
        #expect(off.events.isEmpty)
        #expect(off.lastExclusions()["center 3"] == .centroidOutsideZone(zone: "Center"))
        let holdRule = Harness.rule(
            "center hold", fingers: 2, gesture: .longPress(repeatIntervalMs: nil), zone: TestZones.center,
            mode: .centroid)
        let hold = await run(
            TouchScript().down(fingers: 2, at: (0.5, 0.5), spacing: 0.3).wait(0.6).up(), rules: [holdRule])
        #expect(hold.summaries == ["center hold"])
    }

    @Test func boundariesAreInclusiveAtTheStartAndExclusiveAtTheEnd() async {
        let center = TestZones.center  // x, y in [0.25, 0.75)
        let rule = Harness.rule("c", fingers: 1, gesture: .tap, zone: center)
        let atStart = await run(TouchScript().tap(fingers: 1, at: (0.25, 0.25)), rules: [rule])
        #expect(atStart.summaries == ["c"])
        let atEnd = await run(TouchScript().tap(fingers: 1, at: (0.75, 0.5)), rules: [rule])
        #expect(atEnd.events.isEmpty)
    }

    @Test func wholePadMatchesAnywhere() async {
        let rule = Harness.rule("any", fingers: 1, gesture: .tap)
        for point in [(0.0, 0.0), (1.0, 1.0), (0.5, 0.5), (1.02, -0.01)] {
            let result = await run(TouchScript().tap(fingers: 1, at: point), rules: [rule])
            #expect(result.summaries == ["any"])
        }
    }
}

@Suite("Arbitration")
struct ArbitrationTests {
    @Test func smallerZoneWins() async {
        let whole = Harness.rule("whole", fingers: 2, gesture: .tap)
        let edge = Harness.rule("edge", fingers: 2, gesture: .tap, zone: TestZones.rightEdge)
        let result = await run(TouchScript().tap(fingers: 2, at: (0.9, 0.5), spacing: 0.04), rules: [whole, edge])
        #expect(result.summaries == ["edge"])
        #expect(result.failures(of: "whole") == [.lostToHigherPriority(edge.id)])
        let elsewhere = await run(TouchScript().tap(fingers: 2, at: (0.4, 0.5)), rules: [whole, edge])
        #expect(elsewhere.summaries == ["whole"])
    }

    @Test func priorityOverrides() async {
        let edge = Harness.rule("edge", fingers: 2, gesture: .tap, zone: TestZones.rightEdge)
        let whole = Harness.rule("whole", fingers: 2, gesture: .tap, priority: 1)
        let result = await run(TouchScript().tap(fingers: 2, at: (0.9, 0.5), spacing: 0.04), rules: [edge, whole])
        #expect(result.summaries == ["whole"])
    }

    @Test func requireToFailWaitsForTheHigherCandidate() async {
        // A loose long-press (priority 1) outranks a swipe. The swipe recognizes first but must wait.
        let hold = Harness.rule(
            "hold", fingers: 2, gesture: .longPress(repeatIntervalMs: nil), priority: 1,
            thresholds: overrides { $0.tapMaxMovement = 0.5 })
        let swipe = Harness.rule("swipe", fingers: 2, gesture: .swipe(direction: .up))
        let lifted = TouchScript().down(fingers: 2, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.1)
            .wait(0.1).up()
        let first = await run(lifted, rules: [hold, swipe])
        #expect(first.summaries == ["swipe"])
        let liftTime = lifted.frames().last.map { $0.timestamp - lifted.frameInterval } ?? 0
        #expect(first.events.first?.timestamp == liftTime)  // it waited for the long-press to fail

        let held = TouchScript().down(fingers: 2, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.1)
            .wait(0.5).up()
        let second = await run(held, rules: [hold, swipe])
        #expect(second.summaries == ["hold"])
        #expect(second.failures(of: "swipe") == [.lostToHigherPriority(hold.id)])
    }

    @Test func claimedSessionExcludesOthers() async {
        let swipe = Harness.rule("swipe", fingers: 3, gesture: .swipe(direction: .up))
        let down = Harness.rule("down", fingers: 3, gesture: .swipe(direction: .down))
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.2), over: 0.1)
            .move(by: (0, -0.4), over: 0.1).up()
        let result = await run(script, rules: [swipe, down])
        #expect(result.summaries == ["swipe"])
        #expect(result.failures(of: "down").count == 1)  // it failed once and never ran again
        #expect(result.snapshots.last?.claimedBy == swipe.id)
    }

    @Test func tapAndLongPressNeverConflict() async {
        let tap = Harness.rule("tap", fingers: 1, gesture: .tap)
        let hold = Harness.rule("hold", fingers: 1, gesture: .longPress(repeatIntervalMs: nil))
        let tapped = await run(TouchScript().tap(fingers: 1, at: (0.5, 0.5)), rules: [tap, hold])
        #expect(tapped.summaries == ["tap"])
        let held = await run(TouchScript().down(fingers: 1, at: (0.5, 0.5)).wait(0.6).up(), rules: [tap, hold])
        #expect(held.summaries == ["hold"])
    }

    @Test func candidatesAreSortedByScore() async {
        let rules = [
            Harness.rule("tap", fingers: 2, gesture: .tap),
            Harness.rule("hold", fingers: 2, gesture: .longPress(repeatIntervalMs: nil)),
            Harness.rule("double", fingers: 2, gesture: .doubleTap),
            Harness.rule("up", fingers: 2, gesture: .swipe(direction: .up)),
        ]
        let result = await run(TouchScript().down(fingers: 2, at: (0.5, 0.5)).wait(0.1).up(), rules: rules)
        let names = result.snapshots.first { $0.candidates.count == 4 }?.candidates.map(\.ruleName)
        #expect(names == ["double", "hold", "up", "tap"])
        let scores = result.snapshots.first { $0.candidates.count == 4 }?.candidates.map(\.score)
        #expect(scores == [30, 15, 10, 1])
    }
}
