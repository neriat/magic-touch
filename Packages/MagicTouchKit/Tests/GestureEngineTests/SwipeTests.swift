import ConfigModel
import EngineTestSupport
import Foundation
import GestureEngine
import Testing
import TouchScript

@Suite("Swipe")
struct SwipeTests {
    static let cardinal: [(Direction, (Double, Double))] = [
        (.up, (0, 0.25)), (.down, (0, -0.25)), (.left, (-0.2, 0)), (.right, (0.2, 0)),
    ]

    @Test(arguments: [0, 1, 2, 3])
    func eachCardinalDirection(_ index: Int) async {
        let (direction, delta) = Self.cardinal[index]
        let rules = Direction.allCases.filter { !$0.isDiagonal }.map {
            Harness.rule("swipe \($0.rawValue)", fingers: 4, gesture: .swipe(direction: $0))
        }
        let script = TouchScript().down(fingers: 4, at: (0.5, 0.5)).wait(0.07).move(by: delta, over: 0.2).up()
        let result = await run(script, rules: rules)
        #expect(result.summaries == ["swipe \(direction.rawValue)"])
    }

    @Test func wrongDirectionFails() async {
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let script = TouchScript().down(fingers: 4, at: (0.5, 0.5)).wait(0.07).move(by: (0.2, 0), over: 0.2).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "up") == [.wrongDirection(actual: .right, expected: .up)])
    }

    @Test func ambiguousAngleFailsFourWay() async {
        let rule = Harness.rule("up", fingers: 3, gesture: .swipe(direction: .up))
        // About 50° from horizontal: not dominant enough for a 4-way swipe.
        let script = TouchScript().down(fingers: 3, at: (0.4, 0.4)).wait(0.07).move(by: (0.1, 0.2), over: 0.2).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "up").first.map { if case .wrongDirection = $0 { true } else { false } } == true)
    }

    @Test(arguments: [Direction.upLeft, .upRight, .downLeft, .downRight])
    func eightWayDiagonals(_ direction: Direction) async {
        let rules = Direction.allCases.map {
            Harness.rule($0.rawValue, fingers: 3, gesture: .swipe(direction: $0))
        }
        let radians = direction.angleDegrees * .pi / 180
        let delta = (0.15 * cos(radians) / 1.6, 0.15 * sin(radians))  // equal short-axis distance on both axes
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.5)).wait(0.07).move(by: delta, over: 0.2).up()
        let result = await run(script, rules: rules)
        #expect(result.summaries == [direction.rawValue])
    }

    @Test func onLiftCancelsByMovingBack() async {
        let rule = Harness.rule(
            "up", fingers: 3, gesture: .swipe(direction: .up), thresholds: overrides { $0.swipeFireMode = .onLift })
        let back = TouchScript().down(fingers: 3, at: (0.5, 0.4)).wait(0.07)
            .move(by: (0, 0.2), over: 0.15).move(by: (0, -0.18), over: 0.15).up()
        let cancelled = await run(back, rules: [rule])
        #expect(cancelled.events.isEmpty)
        #expect(cancelled.failures(of: "up").first.map { if case .tooShort = $0 { true } else { false } } == true)

        let sideways = TouchScript().down(fingers: 3, at: (0.4, 0.4)).wait(0.07)
            .move(by: (0, 0.2), over: 0.15).move(by: (0.3, 0), over: 0.15).up()
        let turned = await run(sideways, rules: [rule])
        #expect(turned.events.isEmpty)
        #expect(turned.failures(of: "up").first.map { if case .wrongDirection = $0 { true } else { false } } == true)

        let kept = TouchScript().down(fingers: 3, at: (0.5, 0.4)).wait(0.07).move(by: (0, 0.2), over: 0.15).up()
        let fired = await run(kept, rules: [rule])
        #expect(fired.summaries == ["up"])
        // It fires at lift, not at the threshold.
        #expect(fired.events.first?.timestamp == kept.frames().last.map { $0.timestamp - kept.frameInterval })
    }

    @Test func onLiftThatNeverArmsIsTooShort() async {
        let rule = Harness.rule(
            "up", fingers: 3, gesture: .swipe(direction: .up), thresholds: overrides { $0.swipeFireMode = .onLift })
        let script = TouchScript().down(fingers: 3, at: (0.5, 0.4)).wait(0.07).move(by: (0, 0.05), over: 0.1).up()
        let result = await run(script, rules: [rule])
        #expect(result.failures(of: "up").first?.summary.hasSuffix("< 12%") == true)
    }

    @Test func tooSlowFails() async {
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let slow = TouchScript().down(fingers: 4, at: (0.5, 0.3)).wait(0.07).move(by: (0, 0.15), over: 1.5).up()
        let result = await run(slow, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.failures(of: "up").first.map { if case .tooSlow = $0 { true } else { false } } == true)

        // Crossing the distance only after the time limit also fails.
        let late = TouchScript().down(fingers: 4, at: (0.5, 0.3)).wait(0.85).move(by: (0, 0.3), over: 0.05).up()
        let lateResult = await run(late, rules: [rule])
        #expect(lateResult.events.isEmpty)
        #expect(lateResult.failures(of: "up").first.map { if case .tooSlow = $0 { true } else { false } } == true)
    }

    @Test func movementDuringSettleCounts() async {
        // A fast swipe that is moving while the count settles still reaches the threshold.
        let rule = Harness.rule("up", fingers: 4, gesture: .swipe(direction: .up))
        let script = TouchScript().down(fingers: 4, at: (0.5, 0.3)).move(by: (0, 0.13), over: 0.07).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["up"])
    }
}

@Suite("Edge-swipe")
struct EdgeSwipeTests {
    let rule = Harness.rule("from left", fingers: 2, gesture: .edgeSwipe(edge: .left, direction: .right))

    @Test func startingInTheBandIsRecognized() async {
        let script = TouchScript().down(at: [(0.01, 0.4), (0.02, 0.6)]).wait(0.07).move(by: (0.2, 0), over: 0.15).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["from left"])
    }

    @Test func startingOutsideTheBandDoesNotMatch() async {
        let script = TouchScript().down(at: [(0.2, 0.4), (0.2, 0.6)]).wait(0.07).move(by: (0.2, 0), over: 0.15).up()
        let result = await run(script, rules: [rule])
        #expect(result.events.isEmpty)
        #expect(result.lastExclusions()["from left"] == .notAtEdge(.left))
    }

    @Test(arguments: [Edge.right, .top, .bottom])
    func otherEdges(_ edge: Edge) async {
        let (start, delta): ((Double, Double), (Double, Double)) =
            switch edge {
            case .right: ((0.99, 0.5), (-0.2, 0))
            case .top: ((0.5, 0.99), (0, -0.2))
            case .bottom: ((0.5, 0.01), (0, 0.2))
            case .left: ((0.01, 0.5), (0.2, 0))
            }
        let direction: Direction =
            switch edge {
            case .right: .left
            case .top: .down
            case .bottom, .left: .up
            }
        let rule = Harness.rule("edge", fingers: 1, gesture: .edgeSwipe(edge: edge, direction: direction))
        let script = TouchScript().down(fingers: 1, at: start).wait(0.07).move(by: delta, over: 0.15).up()
        let result = await run(script, rules: [rule])
        #expect(result.summaries == ["edge"])
    }
}
