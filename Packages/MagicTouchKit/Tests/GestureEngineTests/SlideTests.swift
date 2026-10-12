import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchScript

@Suite("Slide")
struct SlideTests {
    static let strip = Harness.rule(
        "strip", fingers: 2, gesture: .slide(axis: .vertical, invert: false), zone: TestZones.rightEdge)

    /// The sum of the steps a rule emitted.
    static func steps(_ result: EngineResult, _ name: String = "strip") -> [Int] {
        result.events.compactMap {
            guard $0.ruleName == name, case .continuousStep(let step) = $0.kind else { return nil }
            return step
        }
    }

    @Test(arguments: [0.10, 0.25, 0.37])
    func stepCountIsDistanceOverStep(_ distance: Double) async {
        // A 16:10 pad: vertical normalized distance equals short-axis distance.
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.3)).wait(0.07).move(by: (0, distance), over: 0.4).up()
        let result = await run(script, rules: [Self.strip])
        #expect(Self.steps(result).reduce(0, +) == Int((distance / 0.04 + 1e-9).rounded(.down)))
        #expect(Self.steps(result).allSatisfy { $0 > 0 })
        let kinds = result.events.map(\.kind)
        #expect(kinds.first == .continuousBegan)
        #expect(kinds.last == .continuousEnded)
    }

    @Test func downIsNegativeAndInvertFlipsTheSign() async {
        let down = TouchScript().down(fingers: 2, at: (0.9, 0.7)).wait(0.07).move(by: (0, -0.2), over: 0.3).up()
        #expect(Self.steps(await run(down, rules: [Self.strip])).reduce(0, +) == -5)
        let inverted = Harness.rule(
            "strip", fingers: 2, gesture: .slide(axis: .vertical, invert: true), zone: TestZones.rightEdge)
        #expect(Self.steps(await run(down, rules: [inverted])).reduce(0, +) == 5)
    }

    @Test func horizontalSlideRightIsPositive() async {
        let rule = Harness.rule("h", fingers: 3, gesture: .slide(axis: .horizontal, invert: false))
        // 0.1 normalized x on a 16:10 pad is 0.16 short-axis units: 4 steps.
        let script = TouchScript().down(fingers: 3, at: (0.4, 0.5)).wait(0.07).move(by: (0.1, 0), over: 0.3).up()
        #expect(Self.steps(await run(script, rules: [rule]), "h").reduce(0, +) == 4)
    }

    @Test func crossAxisMovementAfterBeginIsIgnored() async {
        let script = TouchScript().down(fingers: 2, at: (0.85, 0.3)).wait(0.07)
            .move(by: (0, 0.12), over: 0.2).move(by: (0.05, 0), over: 0.2).up()
        let result = await run(script, rules: [Self.strip])
        #expect(Self.steps(result).reduce(0, +) == 3)
        #expect(result.failures(of: "strip").isEmpty)
    }

    @Test func otherAxisFirstFailsSoASwipeCanWin() async {
        let swipe = Harness.rule("left", fingers: 2, gesture: .swipe(direction: .left))
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.5)).wait(0.07).move(by: (-0.15, 0), over: 0.2).up()
        let result = await run(script, rules: [Self.strip, swipe])
        #expect(result.summaries == ["left"])
        #expect(result.failures(of: "strip") == [.wrongMotion(actual: "horizontal", expected: "vertical")])
    }

    @Test func tooShortNeverBegins() async {
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.5)).wait(0.07).move(by: (0, 0.01), over: 0.1).up()
        let result = await run(script, rules: [Self.strip])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "strip").first.map { if case .tooShort = $0 { true } else { false } } == true)
    }

    @Test func leavingTheZoneWithStartContinues() async {
        // Starts in Right Edge (x ≥ 0.8) and slides up-left out of it.
        let script = TouchScript().down(fingers: 2, at: (0.88, 0.2)).wait(0.07)
            .move(by: (0, 0.1), over: 0.15).move(by: (-0.3, 0.1), over: 0.3).up()
        let result = await run(script, rules: [Self.strip])
        #expect(Self.steps(result).reduce(0, +) == 5)
        #expect(result.events.last?.kind == .continuousEnded)
    }

    @Test func leavingTheZoneWithStayEndsIt() async {
        let rule = Harness.rule(
            "strip", fingers: 2, gesture: .slide(axis: .vertical, invert: false), zone: TestZones.rightEdge,
            mode: .stay)
        let script = TouchScript().down(fingers: 2, at: (0.88, 0.2)).wait(0.07)
            .move(by: (0, 0.1), over: 0.15).move(by: (-0.3, 0.1), over: 0.3).up()
        let result = await run(script, rules: [rule])
        let total = Self.steps(result).reduce(0, +)
        #expect(total >= 2 && total < 5)
        #expect(result.failures(of: "strip") == [.leftZone])
        #expect(result.events.last?.kind == .continuousEnded)
        #expect(result.events.filter { $0.kind == .continuousEnded }.count == 1)
    }

    @Test func zoneSlideClaimsEarlyBeforeAnyMovement() async {
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.3)).wait(0.3).up()
        let result = await run(script, rules: [Self.strip])
        #expect(result.claimed("strip", early: true))
        #expect(result.events.isEmpty)
        let claim = result.claims.first
        #expect(claim?.suppressScroll == true && claim?.suppressGestures == true && claim?.suppressClicks == false)
        // Claimed at settle (60 ms), long before the fingers lift.
        let claimedAt = result.claimTimeline.first { $0.claim.claimed }?.time ?? 0
        #expect(claimedAt - 100 < 0.1)
    }

    @Test func wholePadSlideClaimsOnlyWhenItBegins() async {
        let rule = Harness.rule("pad", fingers: 2, gesture: .slide(axis: .vertical, invert: false))
        let still = TouchScript().down(fingers: 2, at: (0.5, 0.3)).wait(0.3).up()
        #expect(await run(still, rules: [rule]).claims.isEmpty)
        let moving = TouchScript().down(fingers: 2, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.1), over: 0.2).up()
        let result = await run(moving, rules: [rule])
        #expect(result.claimed("pad"))
        #expect(!result.claimed("pad", early: true))
    }

    @Test func accelerationShrinksTheStep() async {
        var thresholds = ThresholdOverrides()
        thresholds.slideAcceleration = true
        let fast = Harness.rule(
            "strip", fingers: 2, gesture: .slide(axis: .vertical, invert: false), zone: TestZones.rightEdge,
            thresholds: thresholds)
        // 0.4 units in 0.25 s = 1.6 units/s: the step is halved.
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.1)).wait(0.07).move(by: (0, 0.4), over: 0.25).up()
        let total = Self.steps(await run(script, rules: [fast])).reduce(0, +)
        #expect(total > 15)
        let plain = Self.steps(await run(script, rules: [Self.strip])).reduce(0, +)
        #expect(plain == 10)
    }

    @Test func higherCandidateMakesTheSlideWaitThenItStepsEverything() async {
        // A 2-finger double-tap in the same zone outranks the slide until the movement fails it.
        let doubleTap = Harness.rule("dt", fingers: 2, gesture: .doubleTap, zone: TestZones.rightEdge)
        let script = TouchScript().down(fingers: 2, at: (0.9, 0.2)).wait(0.07).move(by: (0, 0.2), over: 0.3).up()
        let result = await run(script, rules: [doubleTap, Self.strip])
        #expect(Self.steps(result).reduce(0, +) == 5)
        #expect(result.claimed("strip", early: true))
    }
}
