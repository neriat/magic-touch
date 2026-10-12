import Foundation
import Testing

@testable import TouchCore

/// Builds the synthetic demo recording bundled as `TouchCore/Resources/Demo.mtrec`, which
/// `FakeTouchSource` plays in previews and UI tests.
///
/// Regenerate it with `GENERATE_DEMO_MTREC=1 swift test --filter DemoRecordingTests`.
enum DemoRecording {
    static let deviceID: UInt64 = 0x0700_0000_0000_0001
    static let frameInterval = 1.0 / 120

    static func make() -> MTRecording {
        var builder = Builder()
        builder.slide()
        builder.pause(0.5)
        builder.tap()
        builder.pause(0.5)
        builder.circle()
        let frames = builder.frames
        let header = MTRecHeader(
            app: "0.1.0",
            os: "26.0",
            device: MTRecDevice(id: deviceID, builtIn: true, sizeMM: [160, 100]),
            created: Date(timeIntervalSince1970: 1_790_000_000),
            note: "Demo: two-finger slide on the right edge, three-finger tap, one-finger circle"
        )
        let duration = (frames.last?.timestamp ?? 0) - (frames.first?.timestamp ?? 0)
        return MTRecording(
            header: header, frames: frames, footer: MTRecFooter(frames: frames.count, duration: duration))
    }

    /// Emits frames at 120 Hz.
    struct Builder {
        var frames: [TouchFrame] = []
        var time = 100.0
        var frameNumber: Int32 = 1

        mutating func emit(_ touches: [TouchPoint]) {
            frames.append(TouchFrame(deviceID: deviceID, timestamp: time, frameNumber: frameNumber, touches: touches))
            time += frameInterval
            frameNumber += 1
        }

        mutating func pause(_ seconds: Double) {
            time += seconds
            frameNumber += Int32(seconds / frameInterval)
        }

        func touch(_ id: Int32, _ phase: TouchPhase, _ position: SIMD2<Float>, velocity: SIMD2<Float> = .zero)
            -> TouchPoint
        {
            TouchPoint(
                id: id, phase: phase, position: position, velocity: velocity, size: 1.0 + Float(id % 3) * 0.1,
                angle: 1.45, majorAxis: 10.5, minorAxis: 8.8,
                positionMM: SIMD2((position.x - 0.5) * 160, (position.y - 0.5) * 100))
        }

        /// A finger hovers, then two fingers slide up along the right edge.
        mutating func slide() {
            for step in 0..<6 {
                emit([touch(1, .hovering, [0.86, 0.28 + Float(step) * 0.002])])
            }
            let slideFrames = 72  // 0.6 s
            for step in 0...slideFrames {
                let progress = Float(step) / Float(slideFrames)
                let y = 0.28 + 0.42 * progress
                let velocity: SIMD2<Float> = [0, 0.42 / 0.6]
                let phase: TouchPhase = step == 0 ? .began : .moved
                emit([
                    touch(1, phase, [0.86, y], velocity: velocity),
                    touch(2, phase, [0.93, y + 0.02], velocity: velocity),
                ])
            }
            emit([touch(1, .ended, [0.86, 0.70]), touch(2, .ended, [0.93, 0.72])])
            emit([])
        }

        /// A three-finger tap.
        mutating func tap() {
            let tapPoints: [SIMD2<Float>] = [[0.38, 0.48], [0.5, 0.55], [0.62, 0.49]]
            for step in 0..<14 {
                let phase: TouchPhase = step == 0 ? .began : .stationary
                emit(tapPoints.enumerated().map { touch(Int32(3 + $0.offset), phase, $0.element) })
            }
            emit(tapPoints.enumerated().map { touch(Int32(3 + $0.offset), .ended, $0.element) })
            emit([])
        }

        /// One finger draws a circle (round on a 16:10 pad).
        mutating func circle() {
            let circleFrames = 144  // 1.2 s
            let center: SIMD2<Float> = [0.5, 0.5]
            let radius: SIMD2<Float> = [0.18, 0.18 * 1.6]
            for step in 0...circleFrames {
                let angle = Float(step) / Float(circleFrames) * 2 * .pi
                let position = center + radius * SIMD2(cos(angle), sin(angle))
                let speed = 2 * Float.pi / 1.2
                let velocity = radius * SIMD2(-sin(angle), cos(angle)) * speed
                emit([touch(6, step == 0 ? .began : .moved, position, velocity: velocity)])
            }
            emit([touch(6, .ended, center + radius * SIMD2(1, 0))])
            emit([])
        }
    }

    static var resourceURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // TouchCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // MagicTouchKit
            .appending(path: "Sources/TouchCore/Resources/Demo.mtrec")
    }
}

@Suite struct DemoRecordingTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GENERATE_DEMO_MTREC"] == "1"))
    func regenerateDemoRecording() throws {
        try MTRecWriter.encode(DemoRecording.make()).write(to: DemoRecording.resourceURL)
    }

    @Test func bundledDemoMatchesTheGenerator() throws {
        let bundled = try FakeTouchSource.demoRecording()
        #expect(bundled == DemoRecording.make())
    }

    @Test func bundledDemoIsWellFormed() throws {
        let recording = try FakeTouchSource.demoRecording()
        #expect(recording.frames.count > 200)
        #expect(recording.footer?.frames == recording.frames.count)
        let timestamps = recording.frames.map(\.timestamp)
        #expect(timestamps == timestamps.sorted())
        // Every session ends with an empty frame.
        #expect(recording.frames.last?.touches.isEmpty == true)
        for frame in recording.frames {
            for touch in frame.touches {
                #expect((0...1).contains(touch.position.x) && (0...1).contains(touch.position.y))
            }
        }
    }
}
