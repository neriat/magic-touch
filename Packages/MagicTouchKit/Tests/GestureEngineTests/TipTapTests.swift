import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchScript

@Suite("Tip-tap")
struct TipTapTests {
    static let left = Harness.rule("left", fingers: 2, gesture: .tipTap(side: .left))
    static let right = Harness.rule("right", fingers: 2, gesture: .tipTap(side: .right))

    /// One finger rests at x = 0.5; another taps at `x` after `rest` seconds.
    static func tipTap(at x: Double, rest: Double = 0.15, hold: Double = 0.08) -> TouchScript {
        TouchScript().down(at: [(0.5, 0.5)]).wait(rest).down(at: [(x, 0.5)]).wait(hold).lift(count: 1).wait(0.1).up()
    }

    @Test func leftAndRight() async {
        #expect(await run(Self.tipTap(at: 0.35), rules: [Self.left, Self.right]).summaries == ["left"])
        #expect(await run(Self.tipTap(at: 0.65), rules: [Self.left, Self.right]).summaries == ["right"])
    }

    @Test func firesWhenTheTapLiftsWhileTheAnchorRests() async {
        let script = Self.tipTap(at: 0.65)
        let result = await run(script, rules: [Self.right])
        let lift = script.frames().last?.timestamp ?? 0
        #expect((result.events.first?.timestamp ?? lift) < lift - 0.05)
        let claim = result.claims.first
        #expect(claim?.suppressClicks == true && claim?.suppressScroll == true)
    }

    @Test func repeatsInOneSession() async {
        let script = TouchScript().down(at: [(0.5, 0.5)]).wait(0.15)
            .down(at: [(0.65, 0.5)]).wait(0.08).lift(count: 1).wait(0.1)
            .down(at: [(0.66, 0.5)]).wait(0.08).lift(count: 1).wait(0.1)
            .down(at: [(0.64, 0.5)]).wait(0.08).lift(count: 1).wait(0.1).up()
        let result = await run(script, rules: [Self.right])
        #expect(result.summaries == ["right", "right", "right"])
    }

    @Test func movingAnchorFails() async {
        let script = TouchScript().down(at: [(0.5, 0.5)]).wait(0.15).move(by: (0, 0.08), over: 0.1)
            .down(at: [(0.65, 0.58)]).wait(0.08).lift(count: 1).wait(0.1).up()
        let result = await run(script, rules: [Self.right])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "right").first.map { if case .movedTooMuch = $0 { true } else { false } } == true)
    }

    @Test func slowTapFails() async {
        let result = await run(Self.tipTap(at: 0.65, hold: 0.35), rules: [Self.right])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "right").first.map { if case .tooSlow = $0 { true } else { false } } == true)
    }

    @Test func fingersLandingTogetherAreNotATipTap() async {
        let script = TouchScript().down(at: [(0.5, 0.5), (0.65, 0.5)]).wait(0.08).lift(count: 1).wait(0.2).up()
        let result = await run(script, rules: [Self.right])
        #expect(result.events.isEmpty)
    }

    @Test func threeFingerTipTapUsesTwoAnchors() async {
        let rule = Harness.rule("3 left", fingers: 3, gesture: .tipTap(side: .left))
        let script = TouchScript().down(at: [(0.5, 0.5), (0.58, 0.5)]).wait(0.15).down(at: [(0.38, 0.5)])
            .wait(0.08).lift(count: 1).wait(0.1).up()
        #expect(await run(script, rules: [rule]).summaries == ["3 left"])
        #expect(await run(Self.tipTap(at: 0.35), rules: [rule]).events.isEmpty)
    }

    @Test func outranksTwoFingerCandidates() async {
        let pinch = Harness.rule("pinch", fingers: 2, gesture: .pinch(direction: .outward, continuous: false))
        let tap = Harness.rule("tap", fingers: 2, gesture: .tap)
        let result = await run(Self.tipTap(at: 0.35), rules: [pinch, tap, Self.left])
        #expect(result.summaries == ["left"])
    }
}
