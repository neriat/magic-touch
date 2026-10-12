import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchCore
import TouchScript

@Suite("Robustness")
struct RobustnessTests {
    let tap2 = Harness.rule("2 tap", fingers: 2, gesture: .tap)

    @Test func missingEmptyFrameTimesTheSessionOut() async {
        // Fingers down, then frames stop without a lift.
        let script = TouchScript().down(fingers: 2, at: (0.5, 0.5)).wait(0.05)
        let result = await run(script, rules: [tap2])
        let ended = result.diagnosticKinds.contains { if case .sessionEnded(_, _, true) = $0 { true } else { false } }
        #expect(ended)
        // The next touch starts a fresh session and works.
        let next = TouchScript(startTime: script.currentTime + 0.4).tap(fingers: 2, at: (0.5, 0.5))
        let nextResult = await EngineHarness(rules: [tap2]).run(script.frames() + next.frames())
        #expect(nextResult.summaries.last == "2 tap")
    }

    @Test func deviceInterleaving() async {
        let swipe = Harness.rule("up", fingers: 3, gesture: .swipe(direction: .up))
        let builtIn = TouchScript(deviceID: 1).tap(fingers: 2, at: (0.5, 0.5))
        let magic = TouchScript(device: .magicTrackpad, deviceID: 2).down(fingers: 3, at: (0.5, 0.3)).wait(0.07)
            .move(by: (0, 0.2), over: 0.15).up()
        let frames = TouchScript.merge([builtIn, magic])
        let result = await EngineHarness(rules: [tap2, swipe]).run(frames)
        #expect(Set(result.summaries) == ["2 tap", "up"])
        #expect(Set(result.events.map(\.deviceID)) == [1, 2])
    }

    @Test func palmIsExcluded() async {
        let script = TouchScript().palm(at: (0.5, 0.1)).wait(0.3).tap(fingers: 2, at: (0.5, 0.6)).wait(0.3).up()
        let result = await run(script, rules: [tap2])
        #expect(result.summaries == ["2 tap"])
        #expect(result.snapshots.allSatisfy { $0.maxFingerCount <= 2 })
    }

    @Test func palmCountsWhenRejectionIsOff() async {
        var settings = Settings()
        settings.palmRejection = false
        let script = TouchScript().palm(at: (0.5, 0.1)).tap(fingers: 1, at: (0.5, 0.6)).up()
        let result = await run(script, rules: [tap2], settings: settings)
        #expect(result.snapshots.contains { $0.maxFingerCount == 2 })
    }

    @Test func hoverIsIgnored() async {
        let script = TouchScript().hover(at: (0.3, 0.3)).wait(0.05).tap(fingers: 2, at: (0.6, 0.6)).up()
        let result = await run(script, rules: [tap2])
        #expect(result.summaries == ["2 tap"])
        let onlyHover = await run(TouchScript().hover(at: (0.3, 0.3)).wait(0.2), rules: [tap2])
        #expect(onlyHover.outputs.isEmpty)
    }

    @Test func elevenContactsDoNotCrash() async {
        let script = TouchScript().down(fingers: 11, at: (0.5, 0.5), spacing: 0.08).move(by: (0, 0.1), over: 0.1).up()
        let result = await run(script, rules: [tap2])
        #expect(result.events.isEmpty)
        #expect(result.snapshots.contains { $0.contactCount == 11 })
    }

    @Test func bottomEdgeMarginIgnoresRestingThumbs() async {
        var settings = Settings()
        settings.thresholds.edgeIgnoreMargin = 0.05
        let script = TouchScript().down(at: [(0.5, 0.02)]).wait(0.1).tap(fingers: 2, at: (0.5, 0.6)).wait(0.1).up()
        let result = await run(script, rules: [tap2], settings: settings)
        #expect(result.summaries == ["2 tap"])
        // Magic Trackpads are not affected.
        let magic = TouchScript(device: .magicTrackpad, deviceID: 2).down(at: [(0.5, 0.02)]).wait(0.1).up()
        let magicResult = await EngineHarness(rules: [], settings: settings).run(magic.frames())
        #expect(magicResult.snapshots.contains { $0.contactCount == 1 })
    }

    @Test func fingerThatBecomesAPalmStopsCounting() async {
        let frames: [TouchFrame] = [
            TouchFrame(
                deviceID: 1, timestamp: 1, frameNumber: 0,
                touches: [TouchPoint(id: 1, phase: .began, position: SIMD2(0.5, 0.5))]),
            TouchFrame(
                deviceID: 1, timestamp: 1.01, frameNumber: 1,
                touches: [TouchPoint(id: 1, phase: .moved, position: SIMD2(0.5, 0.5), size: 3)]),
            TouchFrame(
                deviceID: 1, timestamp: 1.02, frameNumber: 2,
                touches: [TouchPoint(id: 1, phase: .moved, position: SIMD2(0.5, 0.5), size: 3)]),
        ]
        let result = await EngineHarness(rules: [tap2]).run(frames)
        #expect(result.diagnosticKinds.contains { if case .sessionEnded(_, _, false) = $0 { true } else { false } })
    }

    @Test func contactThatVanishesWithoutEndedLifts() async {
        let frames: [TouchFrame] = [
            TouchFrame(
                deviceID: 1, timestamp: 1, frameNumber: 0,
                touches: [
                    TouchPoint(id: 1, phase: .began, position: SIMD2(0.4, 0.5)),
                    TouchPoint(id: 2, phase: .began, position: SIMD2(0.5, 0.5)),
                ]),
            TouchFrame(
                deviceID: 1, timestamp: 1.05, frameNumber: 1,
                touches: [TouchPoint(id: 1, phase: .stationary, position: SIMD2(0.4, 0.5))]),
            TouchFrame(deviceID: 1, timestamp: 1.06, frameNumber: 2, touches: []),
        ]
        let result = await EngineHarness(rules: [tap2]).run(frames)
        #expect(result.summaries == ["2 tap"])
    }

    @Test func jitterWithinLimitsStillTaps() async {
        let script = TouchScript().jitter(amplitude: 0.003).tap(fingers: 2, at: (0.5, 0.5), duration: 0.12)
        let result = await run(script, rules: [tap2])
        #expect(result.summaries == ["2 tap"])
    }

    @Test func invalidRulesAreSkippedAndListed() async {
        let rules = [
            Harness.rule("zero", fingers: 0, gesture: .tap),
            Rule(
                name: "no zone", profileID: Harness.defaultProfile.id,
                trigger: Trigger(fingers: 2, zoneID: UUID(), gesture: .tap)),
            Harness.rule("tip-tap", fingers: 1, gesture: .tipTap(side: .left)),
            tap2,
        ]
        let ruleSet = CompiledRuleSet(config: MagicTouchConfig(profiles: [Harness.defaultProfile], rules: rules))
        #expect(ruleSet.rules.map(\.name) == ["2 tap"])
        #expect(ruleSet.invalid.map(\.name) == ["zero", "no zone", "tip-tap"])
        let result = await run(TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: rules)
        #expect(result.summaries == ["2 tap"])
        let reasons = result.lastExclusions()
        #expect(reasons["tip-tap"] == .invalid("a tip-tap needs at least 2 fingers (the resting ones plus the tap)"))
        #expect(reasons["no zone"] == .invalid("zone not found"))
    }

    @Test func demoRecordingReplaysThroughTheEngine() async throws {
        let recording = try FakeTouchSource.demoRecording()
        let rule = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)
        var context = EngineContext()
        context.devices = [
            recording.header.device.id: DeviceTraits(
                aspectRatio: recording.header.device.sizeMM.map { $0.x / $0.y } ?? 1.6,
                isBuiltIn: recording.header.device.builtIn)
        ]
        let result = await EngineHarness(rules: [rule], context: context).run(recording.frames)
        #expect(result.summaries == ["3-finger tap"])
    }
}

@Suite("Dry run")
struct DryRunTests {
    @Test func globalDryRunMarksEvents() async {
        let rule = Harness.rule("tap", fingers: 2, gesture: .tap)
        let result = await run(
            TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [rule], context: EngineContext(dryRun: true))
        #expect(result.events.map(\.dryRun) == [true])
        #expect(result.claims.first?.claimed == true)  // suppression still applies
    }

    @Test func perRuleDryRunMarksOnlyThatRule() async {
        let test = Harness.rule("test", fingers: 2, gesture: .tap, dryRun: true)
        let live = Harness.rule("live", fingers: 3, gesture: .tap)
        let two = await run(TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [test, live])
        #expect(two.events.map(\.dryRun) == [true])
        let three = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5)), rules: [test, live])
        #expect(three.events.map(\.dryRun) == [false])
    }
}
