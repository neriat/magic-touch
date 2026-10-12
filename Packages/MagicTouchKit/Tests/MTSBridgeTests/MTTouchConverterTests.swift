import CMultitouch
import Testing
import TouchCore

@testable import MTSBridge

/// Builds a synthetic `MTTouch`, as MultitouchSupport would deliver it.
func mtTouch(
    id: Int32,
    state: MTTouchState,
    x: Float,
    y: Float,
    velocity: (Float, Float) = (0, 0),
    timestamp: Double = 1
) -> MTTouch {
    var touch = MTTouch()
    touch.frame = 1
    touch.timestamp = timestamp
    touch.identifier = id
    touch.state = state
    touch.fingerID = 2
    touch.handID = 1
    touch.normalized = MTVector(position: MTPoint(x: x, y: y), velocity: MTPoint(x: velocity.0, y: velocity.1))
    touch.size = 0.9
    touch.angle = 1.57
    touch.majorAxis = 12.1
    touch.minorAxis = 9.4
    touch.absolute = MTVector(position: MTPoint(x: 31.2, y: -4.5), velocity: MTPoint(x: 0, y: 0))
    touch.density = 0.4
    return touch
}

extension MTTouchConverter {
    /// Converts an array of synthetic touches.
    mutating func convert(_ touches: [MTTouch], timestamp: Double = 1, frameNumber: Int32 = 1) -> TouchFrame {
        touches.withUnsafeBufferPointer { convert($0, deviceID: 42, timestamp: timestamp, frameNumber: frameNumber) }
    }
}

@Suite struct LayoutTests {
    @Test func mtTouchIs96Bytes() {
        #expect(MemoryLayout<MTTouch>.size == 96)
        #expect(MemoryLayout<MTTouch>.stride == 96)
        #expect(MTSBridgeModule.mtTouchSize == 96)
        #expect(MTSBridgeModule.headerLayoutVersion == 1)
        #expect(MemoryLayout<MTTouch>.offset(of: \MTTouch.normalized) == 32)
        #expect(MemoryLayout<MTTouch>.offset(of: \MTTouch.absolute) == 68)
        #expect(MemoryLayout<MTTouch>.offset(of: \MTTouch.density) == 92)
    }
}

@Suite struct PhaseMappingTests {
    struct Case {
        var state: MTTouchState
        var wasActive: Bool
        var moved: Bool
        var expected: TouchPhase?

        init(_ state: MTTouchState, _ wasActive: Bool, _ moved: Bool, _ expected: TouchPhase?) {
            self.state = state
            self.wasActive = wasActive
            self.moved = moved
            self.expected = expected
        }
    }

    static let cases: [Case] = [
        Case(MTTouchStateMakeTouch, false, false, .began),
        Case(MTTouchStateMakeTouch, true, true, .moved),
        Case(MTTouchStateMakeTouch, true, false, .stationary),
        Case(MTTouchStateTouching, true, true, .moved),
        Case(MTTouchStateTouching, true, false, .stationary),
        Case(MTTouchStateTouching, false, false, .began),
        Case(MTTouchStateBreakTouch, true, false, .ended),
        Case(MTTouchStateBreakTouch, false, false, nil),
        Case(MTTouchStateStartInRange, false, false, .hovering),
        Case(MTTouchStateHoverInRange, false, false, .hovering),
        Case(MTTouchStateLingerInRange, false, false, .hovering),
        Case(MTTouchStateLingerInRange, true, false, .ended),
        Case(MTTouchStateNotTracking, false, false, nil),
        Case(MTTouchStateNotTracking, true, false, .ended),
        Case(MTTouchStateOutOfRange, false, false, nil),
        Case(MTTouchStateOutOfRange, true, false, .ended),
        Case(MTTouchState(rawValue: 42), false, false, nil),
        Case(MTTouchState(rawValue: 42), true, false, .ended),
    ]

    @Test(arguments: 0..<cases.count)
    func mapsState(index: Int) {
        let item = Self.cases[index]
        let phase = MTTouchConverter.phase(forState: item.state.rawValue, wasActive: item.wasActive, moved: item.moved)
        #expect(phase == item.expected, "state \(item.state.rawValue) active \(item.wasActive) moved \(item.moved)")
    }
}

@Suite struct MTTouchConverterTests {
    @Test func copiesEveryField() throws {
        var converter = MTTouchConverter()
        let frame = converter.convert(
            [mtTouch(id: 3, state: MTTouchStateMakeTouch, x: 0.81, y: 0.42, velocity: (0, 1.2))],
            timestamp: 12.5, frameNumber: 7)
        #expect(frame.deviceID == 42)
        #expect(frame.timestamp == 12.5)
        #expect(frame.frameNumber == 7)
        let point = try #require(frame.touches.first)
        #expect(point.id == 3)
        #expect(point.phase == .began)
        #expect(point.position == [0.81, 0.42])  // origin bottom-left, no flip
        #expect(point.velocity == [0, 1.2])
        #expect(point.size == 0.9)
        #expect(point.angle == 1.57)
        #expect(point.majorAxis == 12.1)
        #expect(point.minorAxis == 9.4)
        #expect(point.positionMM == [31.2, -4.5])
    }

    @Test func followsAContactThroughItsLifecycle() {
        var converter = MTTouchConverter()
        let phases = [
            converter.convert([mtTouch(id: 1, state: MTTouchStateHoverInRange, x: 0.5, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.5, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateTouching, x: 0.51, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5102, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateBreakTouch, x: 0.51, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateLingerInRange, x: 0.51, y: 0.5)]),
            converter.convert([mtTouch(id: 1, state: MTTouchStateOutOfRange, x: 0.51, y: 0.5)]),
            converter.convert([]),
        ].map { $0.touches.map(\.phase) }
        #expect(
            phases == [
                [.hovering], [.began], [.stationary], [.moved], [.stationary], [.ended], [.hovering], [], [],
            ])
        #expect(converter.activeIDs.isEmpty)
    }

    @Test func slowDriftAccumulatesIntoAMove() {
        var converter = MTTouchConverter()
        _ = converter.convert([mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.5, y: 0.5)])
        // 0.0003 per frame is below the threshold, but the second step crosses it from the anchor.
        let first = converter.convert([mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5003, y: 0.5)])
        let second = converter.convert([mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5006, y: 0.5)])
        #expect(first.touches.first?.phase == .stationary)
        #expect(second.touches.first?.phase == .moved)
    }

    @Test func emptyFrameIsForwarded() {
        var converter = MTTouchConverter()
        let frame = converter.convert([], timestamp: 3, frameNumber: 9)
        #expect(frame.touches.isEmpty)
        #expect(frame.frameNumber == 9)
    }

    @Test func missingActiveContactsEndAtTheirLastPosition() {
        var converter = MTTouchConverter()
        _ = converter.convert([
            mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.2, y: 0.3),
            mtTouch(id: 2, state: MTTouchStateMakeTouch, x: 0.6, y: 0.7),
        ])
        let frame = converter.convert([mtTouch(id: 2, state: MTTouchStateTouching, x: 0.6, y: 0.7)])
        #expect(frame.touches.map(\.id) == [2, 1])
        #expect(frame.touches.last?.phase == .ended)
        #expect(frame.touches.last?.position == [0.2, 0.3])
        #expect(converter.activeIDs == [2])

        // An empty frame while a contact is still active ends it.
        let last = converter.convert([])
        #expect(last.touches.map(\.phase) == [.ended])
        let after = converter.convert([])
        #expect(after.touches.isEmpty)
    }

    @Test func liftingIntoHoverEndsWhereTheFingerTouched() {
        var converter = MTTouchConverter()
        _ = converter.convert([mtTouch(id: 5, state: MTTouchStateMakeTouch, x: 0.4, y: 0.4)])
        let frame = converter.convert([mtTouch(id: 5, state: MTTouchStateLingerInRange, x: 0.45, y: 0.47)])
        #expect(frame.touches.first?.phase == .ended)
        #expect(frame.touches.first?.position == [0.4, 0.4])
    }

    @Test func duplicateIDsAreIgnored() {
        var converter = MTTouchConverter()
        let frame = converter.convert([
            mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.2, y: 0.3),
            mtTouch(id: 1, state: MTTouchStateMakeTouch, x: 0.8, y: 0.3),
        ])
        #expect(frame.touches.count == 1)
        #expect(frame.touches.first?.position.x == 0.2)
    }

    @Test func elevenContactsDoNotCrash() {
        var converter = MTTouchConverter()
        let touches = (0..<11).map { mtTouch(id: Int32($0), state: MTTouchStateMakeTouch, x: Float($0) / 11, y: 0.5) }
        #expect(converter.convert(touches).touches.count == 11)
    }
}

@Suite struct LayoutSanityCheckerTests {
    private func run(good: Int, bad: Int) -> LayoutSanityChecker {
        var checker = LayoutSanityChecker()
        var touches: [MTTouch] = []
        for index in 0..<(good + bad) {
            var touch = mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5, y: 0.5, timestamp: Double(index))
            if index < bad { touch.normalized.position.x = 37 }
            touches.append(touch)
        }
        touches.withUnsafeBufferPointer { checker.inspect($0) }
        return checker
    }

    @Test func passesPlausibleContacts() {
        #expect(run(good: 200, bad: 0).verdict == .passed)
        #expect(run(good: 190, bad: 10).verdict == .passed)  // exactly 5% is tolerated
    }

    @Test func failsWhenMoreThanFivePercentAreImplausible() {
        let checker = run(good: 189, bad: 11)
        #expect(checker.verdict == .failed)
        #expect(checker.failures == 11)
    }

    @Test func keepsCheckingUntilTheSampleIsComplete() {
        #expect(run(good: 50, bad: 50).verdict == .checking)
    }

    @Test func detectsEachKindOfFailure() {
        #expect(LayoutSanityChecker.isPlausible(mtTouch(id: 0, state: MTTouchStateTouching, x: 1.02, y: -0.01)))
        #expect(!LayoutSanityChecker.isPlausible(mtTouch(id: -1, state: MTTouchStateTouching, x: 0.5, y: 0.5)))
        #expect(!LayoutSanityChecker.isPlausible(mtTouch(id: 1, state: MTTouchState(rawValue: 9), x: 0.5, y: 0.5)))
        #expect(!LayoutSanityChecker.isPlausible(mtTouch(id: 1, state: MTTouchStateTouching, x: .nan, y: 0.5)))
        #expect(!LayoutSanityChecker.isPlausible(mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5, y: 1.2)))
    }

    @Test func countsTimestampsThatGoBackwards() {
        var checker = LayoutSanityChecker()
        let touches = (0..<200).map { index in
            mtTouch(id: 1, state: MTTouchStateTouching, x: 0.5, y: 0.5, timestamp: index % 2 == 0 ? 100 : 1)
        }
        touches.withUnsafeBufferPointer { checker.inspect($0) }
        #expect(checker.verdict == .failed)
        #expect(checker.failures == 100)
    }
}
