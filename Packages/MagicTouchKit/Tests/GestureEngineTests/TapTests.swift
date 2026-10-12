import ConfigModel
import EngineTestSupport
import GestureEngine
import Testing
import TouchScript

@Suite("Tap")
struct TapTests {
    let rule = Harness.rule("3-finger tap", fingers: 3, gesture: .tap)

    @Test func recognizedWithinLimits() async {
        let result = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5), duration: 0.1), rules: [rule])
        #expect(result.summaries == ["3-finger tap"])
        #expect(result.events.first?.dryRun == false)
        #expect(result.failures(of: "3-finger tap").isEmpty)
    }

    @Test func failsWhenTooLong() async {
        let result = await run(TouchScript().tap(fingers: 3, at: (0.5, 0.5), duration: 0.3), rules: [rule])
        #expect(result.events.isEmpty)
        guard case .tooSlow(let actual, let limit) = result.failures(of: "3-finger tap").first else {
            Issue.record("expected tooSlow, got \(result.failures(of: "3-finger tap"))")
            return
        }
        #expect(actual > limit)
        #expect(limit == 0.2)
    }

    @Test func failsWhenMoved() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).move(by: (0.06, 0), over: 0.08).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        let failure = result.failures(of: "3-finger tap").first
        guard case .movedTooMuch(let actual, let limit) = failure else {
            Issue.record("expected movedTooMuch, got \(String(describing: failure))")
            return
        }
        #expect(actual > 0.03 && limit == 0.03)
        #expect(failure?.summary.hasPrefix("moved ") == true)
        #expect(failure?.summary.hasSuffix("> 3%") == true)
    }

    @Test func unevenLiftOrderStillCounts() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.05).up(stagger: 40)
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["3-finger tap"])
    }

    @Test func veryFastTapBeforeSettling() async {
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.02).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["3-finger tap"])
    }

    @Test func wrongFingerCountIsNotACandidate() async {
        let result = await run(TouchScript().tap(fingers: 2, at: (0.5, 0.5)), rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.lastExclusions()["3-finger tap"] == .fingers(expected: 3, actual: 2))
    }
}
