import CoreGraphics
import Testing
import TouchCore

@testable import MagicTouchUI

@Suite struct ViewPointTests {
    let size = CGSize(width: 400, height: 250)

    @Test func flipsTheYAxis() {
        // Trackpad origin is bottom-left (docs/03 §4); SwiftUI's is top-left.
        #expect(TrackpadCanvas.viewPoint([0, 0], in: size) == CGPoint(x: 0, y: 250))
        #expect(TrackpadCanvas.viewPoint([1, 1], in: size) == CGPoint(x: 400, y: 0))
        #expect(TrackpadCanvas.viewPoint([0, 1], in: size) == CGPoint(x: 0, y: 0))
        #expect(TrackpadCanvas.viewPoint([0.5, 0.25], in: size) == CGPoint(x: 200, y: 187.5))
    }

    @Test func flipsVelocityToo() {
        let vector = TrackpadCanvas.viewVector([0.5, 0.5], in: size)
        #expect(vector.dx == 200)
        #expect(vector.dy == -125)  // moving up on the pad is moving up on screen
    }

    @Test func clampsFingerSize() {
        #expect(TrackpadCanvas.fingerDiameter(forSize: 0) == 18)
        #expect(TrackpadCanvas.fingerDiameter(forSize: 10) == 44)
        let medium = TrackpadCanvas.fingerDiameter(forSize: 0.75)
        #expect(medium > 18 && medium < 44)
    }

    @Test func drawsEllipsesWhenAxesAreKnown() {
        let circle = TrackpadCanvas.fingerAxes(for: TouchPoint(id: 1, phase: .moved, position: .zero, size: 1))
        #expect(circle.width == circle.height)
        let ellipse = TrackpadCanvas.fingerAxes(
            for: TouchPoint(id: 1, phase: .moved, position: .zero, size: 1, majorAxis: 12, minorAxis: 9))
        #expect(ellipse.width > ellipse.height)
    }

    @Test func picksColorsByIDModuloTen() {
        #expect(TouchPalette.colors.count == 10)
        #expect(TouchPalette.index(for: 3) == 3)
        #expect(TouchPalette.index(for: 13) == 3)
        #expect(TouchPalette.index(for: -3) == 3)
    }
}

@Suite struct TrailTests {
    @Test func keepsOnlyTheLast300Milliseconds() {
        let start = ContinuousClock.now
        let frames = (0..<10).map { index in
            ReceivedFrame(
                frame: TouchFrame(
                    deviceID: 1, timestamp: Double(index) / 10, frameNumber: Int32(index),
                    touches: [
                        TouchPoint(id: 1, phase: .moved, position: [Float(index) / 10, 0.5]),
                        TouchPoint(id: 9, phase: .hovering, position: [0.5, 0.5]),
                    ]),
                receivedAt: start + .milliseconds(100 * index))
        }
        let trails = TouchTrail.trails(from: frames, now: start + .milliseconds(900))
        #expect(trails.map(\.id) == [1])  // hovering contacts leave no trail
        let points = trails.first?.points ?? []
        #expect(points.map(\.position.x) == [0.6, 0.7, 0.8, 0.9])
        #expect(points.first?.age == 1)
        #expect(points.last?.age == 0)
    }

    @Test func needsTwoPointsForATrail() {
        let now = ContinuousClock.now
        let frame = ReceivedFrame(
            frame: TouchFrame(
                deviceID: 1, timestamp: 0, frameNumber: 0,
                touches: [TouchPoint(id: 1, phase: .began, position: [0.5, 0.5])]),
            receivedAt: now)
        #expect(TouchTrail.trails(from: [frame], now: now).isEmpty)
    }
}

@MainActor
@Suite struct PlaygroundModelTests {
    @Test func goesLiveOnTouchAndIdlesAfterTheDelay() async throws {
        let source = FakeTouchSource(recording: try FakeTouchSource.demoRecording(), autoplay: false)
        source.start()
        let model = PlaygroundModel(source: source)
        let runner = Task { await model.run() }
        defer { runner.cancel() }
        while source.hub.subscriberCount == 0 { await Task.yield() }

        #expect(!model.isLive)
        source.hub.receive(
            TouchFrame(
                deviceID: 1, timestamp: 0, frameNumber: 0,
                touches: [TouchPoint(id: 1, phase: .began, position: [0.5, 0.5])]))
        let deadline = ContinuousClock.now + .seconds(5)
        while !model.isLive, ContinuousClock.now < deadline { await Task.yield() }
        #expect(model.isLive)

        model.refresh(now: .now + .seconds(2))
        #expect(!model.isLive)
        #expect(model.stats.totalFrames == 1)
    }

    @Test func filtersVisibleDevices() throws {
        let source = FakeTouchSource(recording: try FakeTouchSource.demoRecording(), autoplay: false)
        let model = PlaygroundModel(source: source)
        #expect(model.visibleDevices.count == 1)
        model.selection = .device(12_345)  // unknown: fall back to every device
        #expect(model.visibleDevices.count == 1)
    }
}
