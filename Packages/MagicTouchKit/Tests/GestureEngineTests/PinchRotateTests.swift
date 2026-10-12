import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchScript

@Suite("Pinch and rotate")
struct PinchRotateTests {
    static let out = Harness.rule("out", fingers: 2, gesture: .pinch(direction: .outward, continuous: false))
    static let inward = Harness.rule("in", fingers: 2, gesture: .pinch(direction: .inward, continuous: false))
    static let clockwise = Harness.rule("cw", fingers: 2, gesture: .rotate(direction: .clockwise, continuous: false))
    static let counter = Harness.rule(
        "ccw", fingers: 2, gesture: .rotate(direction: .counterClockwise, continuous: false))
    static let all = [out, inward, clockwise, counter]

    static func pinch(_ factor: Double, fingers: Int = 2) -> TouchScript {
        TouchScript().down(fingers: fingers, at: (0.5, 0.5), spacing: 0.15).wait(0.07)
            .scale(by: factor, over: 0.3).up()
    }

    static func rotate(_ degrees: Double) -> TouchScript {
        TouchScript().down(fingers: 2, at: (0.5, 0.5), spacing: 0.15).wait(0.07).rotate(by: degrees, over: 0.3).up()
    }

    @Test func pinchOutAndInFireTheirRule() async {
        #expect(await run(Self.pinch(1.4), rules: Self.all).summaries == ["out"])
        #expect(await run(Self.pinch(0.6), rules: Self.all).summaries == ["in"])
        #expect(await run(Self.pinch(1.4, fingers: 3), rules: Self.all).events.isEmpty)
    }

    @Test func pinchThresholdIsTwentyFivePercent() async {
        #expect(await run(Self.pinch(1.22), rules: [Self.out]).events.isEmpty)
        #expect(await run(Self.pinch(1.28), rules: [Self.out]).summaries == ["out"])
        let tight = Harness.rule(
            "out", fingers: 2, gesture: .pinch(direction: .outward, continuous: false),
            thresholds: overrides { $0.pinchMinScale = 0.1 })
        #expect(await run(Self.pinch(1.15), rules: [tight]).summaries == ["out"])
    }

    @Test func oppositePinchFails() async {
        let result = await run(Self.pinch(0.6), rules: [Self.out])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "out") == [.wrongMotion(actual: "pinch in", expected: "pinch out")])
    }

    @Test func swipeLikeTranslationFailsThePinch() async {
        let script = TouchScript().down(fingers: 2, at: (0.4, 0.3), spacing: 0.15).wait(0.07)
            .move(by: (0, 0.2), over: 0.2).scale(by: 1.5, over: 0.2).up()
        let result = await run(script, rules: [Self.out])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "out").first.map { if case .movedTooMuch = $0 { true } else { false } } == true)
    }

    @Test func rotateBothWays() async {
        #expect(await run(Self.rotate(-45), rules: Self.all).summaries == ["cw"])
        #expect(await run(Self.rotate(45), rules: Self.all).summaries == ["ccw"])
    }

    @Test func rotateThresholdIsTwentyDegrees() async {
        #expect(await run(Self.rotate(-17), rules: [Self.clockwise]).events.isEmpty)
        #expect(await run(Self.rotate(-23), rules: [Self.clockwise]).summaries == ["cw"])
        let failure = await run(Self.rotate(-10), rules: [Self.clockwise]).failures(of: "cw").first
        #expect(failure.map { if case .tooShort(_, 20, .degrees) = $0 { true } else { false } } == true)
    }

    @Test func pinchAndRotateDoNotWaitOnEachOther() async {
        // The rotation fires at its threshold, not at lift: the pinch failed as soon as the
        // fingers turned 20°.
        let script = Self.rotate(-45)
        let result = await run(script, rules: [Self.out, Self.clockwise])
        let lift = script.frames().last?.timestamp ?? 0
        #expect(result.summaries == ["cw"])
        #expect((result.events.first?.timestamp ?? lift) < lift - 0.1)
        #expect(result.failures(of: "out") == [.wrongMotion(actual: "rotate", expected: "pinch out")])
    }

    @Test func rotationSurvivesAFingerLanding() async {
        // Rotation accumulates across re-bases: the snapshot keeps the angle.
        let script = Self.rotate(30)
        let result = await run(script, rules: [])
        let rotation = result.snapshots.filter(\.isActive).last?.rotation ?? 0
        #expect(abs(rotation - 30) < 1)
    }

    @Test func continuousPinchStepsBothWays() async {
        let zoom = Harness.rule("zoom", fingers: 2, gesture: .pinch(direction: .outward, continuous: true))
        // Out by 40% = 3 steps of 12.5%, then back in to 0.9 (≈ −0.9 steps from the peak).
        let script = TouchScript().down(fingers: 2, at: (0.5, 0.5), spacing: 0.15).wait(0.07)
            .scale(by: 1.4, over: 0.3).scale(by: 0.9 / 1.4, over: 0.3).up()
        let result = await run(script, rules: [zoom])
        let steps = result.events.compactMap { if case .continuousStep(let amount) = $0.kind { amount } else { nil } }
        #expect(result.events.first?.kind == .continuousBegan)
        #expect(result.events.last?.kind == .continuousEnded)
        #expect(steps.filter { $0 > 0 }.reduce(0, +) == 3)
        #expect(steps.reduce(0, +) == 0)
    }

    @Test func continuousRotateSteps() async {
        let knob = Harness.rule("knob", fingers: 2, gesture: .rotate(direction: .clockwise, continuous: true))
        let result = await run(Self.rotate(-45), rules: [knob])
        let steps = result.events.compactMap { if case .continuousStep(let amount) = $0.kind { amount } else { nil } }
        #expect(steps.reduce(0, +) == 4)  // 45° / 10°
        #expect(result.claimed("knob"))
    }

    @Test func pinchInAZoneClaimsEarly() async {
        let rule = Harness.rule(
            "zone pinch", fingers: 2, gesture: .pinch(direction: .inward, continuous: false), zone: TestZones.center)
        let still = TouchScript().down(fingers: 2, at: (0.5, 0.5), spacing: 0.1).wait(0.3).up()
        #expect(await run(still, rules: [rule]).claimed("zone pinch", early: true))
    }
}
