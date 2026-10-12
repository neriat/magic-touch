import Testing

@testable import TouchCore

@Suite struct FrameHubTests {
    private func frame(device: UInt64 = 1, number: Int32, touches: [TouchPoint] = []) -> TouchFrame {
        TouchFrame(deviceID: device, timestamp: Double(number) / 120, frameNumber: number, touches: touches)
    }

    @Test func subscribersReceiveFramesInOrder() async {
        let hub = FrameHub()
        let stream = hub.frames()
        for number in 0..<5 {
            hub.receive(frame(number: Int32(number)))
        }
        var received: [Int32] = []
        for await frame in stream {
            received.append(frame.frameNumber)
            if received.count == 5 { break }
        }
        #expect(received == [0, 1, 2, 3, 4])
        #expect(hub.history.frames(device: 1).count == 5)
    }

    @Test func aSlowSubscriberDropsTheOldestFramesAndCountsThem() async {
        let hub = FrameHub()
        let stream = hub.frames()
        let total = FrameHub.subscriberBufferSize + 44
        for number in 0..<total {
            hub.receive(frame(number: Int32(number)))
        }
        #expect(hub.stats(device: 1).droppedFrames == 44)
        #expect(hub.stats(device: 1).totalFrames == total)

        var first: Int32?
        for await frame in stream {
            first = frame.frameNumber
            break
        }
        #expect(first == 44)  // the newest 256 frames were kept
    }

    @Test func everySubscriberGetsEveryFrame() async {
        let hub = FrameHub()
        let streams = [hub.frames(), hub.frames()]
        #expect(hub.subscriberCount == 2)
        hub.receive(frame(number: 1))
        for stream in streams {
            var iterator = stream.makeAsyncIterator()
            #expect(await iterator.next()?.frameNumber == 1)
        }
    }

    @Test func cancellingTheConsumerUnsubscribes() async {
        let hub = FrameHub()
        let task = Task {
            for await _ in hub.frames() {}
        }
        while hub.subscriberCount == 0 { await Task.yield() }
        task.cancel()
        await task.value
        #expect(hub.subscriberCount == 0)
    }

    @Test func measuresFrameRateAndGoesQuietWhenIdle() {
        let hub = FrameHub()
        let start = ContinuousClock.now
        for index in 0...120 {
            hub.receive(frame(number: Int32(index)), at: start + .nanoseconds(Int64(index) * 1_000_000_000 / 120))
        }
        let rate = hub.stats(device: 1, now: start + .milliseconds(1_005)).framesPerSecond
        #expect(abs(rate - 120) < 1)
        #expect(hub.stats(device: 1, now: start + .seconds(5)).framesPerSecond == 0)
        #expect(hub.stats(device: 99).totalFrames == 0)
    }

    @Test func tracksTheLastTouch() {
        let hub = FrameHub()
        let start = ContinuousClock.now
        hub.receive(frame(number: 1), at: start)
        #expect(hub.lastTouchAt == nil)
        let touch = TouchPoint(id: 1, phase: .began, position: [0.5, 0.5])
        hub.receive(frame(number: 2, touches: [touch]), at: start + .milliseconds(10))
        hub.receive(frame(number: 3), at: start + .milliseconds(20))
        #expect(hub.lastTouchAt == start + .milliseconds(10))
        #expect(hub.lastFrameAt(device: 1) == start + .milliseconds(20))
    }

    @Test func combinesStatsAcrossDevices() {
        let hub = FrameHub()
        hub.receive(frame(device: 1, number: 1))
        hub.receive(frame(device: 2, number: 1))
        hub.receive(frame(device: 2, number: 2))
        #expect(hub.combinedStats().totalFrames == 3)
    }
}

@Suite struct TouchFrameTests {
    @Test func contactCountIgnoresHoverAndEnded() {
        let frame = TouchFrame(
            deviceID: 1, timestamp: 0, frameNumber: 0,
            touches: [
                TouchPoint(id: 1, phase: .began, position: .zero),
                TouchPoint(id: 2, phase: .moved, position: .zero),
                TouchPoint(id: 3, phase: .stationary, position: .zero),
                TouchPoint(id: 4, phase: .ended, position: .zero),
                TouchPoint(id: 5, phase: .hovering, position: .zero),
            ])
        #expect(frame.contactCount == 3)
    }
}

@Suite struct DistanceNormTests {
    @Test func usesTheShorterAxisAsTheUnit() {
        // 16:10 pad: x spans 1.6 shorter-axis units.
        #expect(abs(distanceNorm([0, 0], [0.1, 0], aspectRatio: 1.6) - 0.16) < 1e-6)
        #expect(abs(distanceNorm([0, 0], [0, 0.1], aspectRatio: 1.6) - 0.1) < 1e-6)
        #expect(abs(distanceNorm([0.2, 0.2], [0.5, 0.6], aspectRatio: 1) - 0.5) < 1e-6)
    }

    @Test func handlesPortraitAndUnknownSizes() {
        // 10:16 (portrait): y spans 1.6 shorter-axis units.
        #expect(abs(distanceNorm([0, 0], [0, 0.1], aspectRatio: 0.625) - 0.16) < 1e-6)
        #expect(abs(distanceNorm([0, 0], [0.1, 0], aspectRatio: 0) - 0.16) < 1e-6)  // falls back to 16:10
    }

    @Test func deviceInfoDerivesAspectAndScale() {
        let pad = DeviceInfo(id: 1, name: "Pad", isBuiltIn: true, surfaceSizeMM: [160, 100])
        #expect(pad.aspectRatio == 1.6)
        #expect(abs(pad.minorAxisScale - 0.625) < 1e-6)
        #expect(abs(distanceNorm([0, 0], [1, 0], device: pad) - 1.6) < 1e-6)
        let unknown = DeviceInfo(id: 2, name: "Pad", isBuiltIn: false, surfaceSizeMM: nil)
        #expect(unknown.aspectRatio == DeviceInfo.fallbackAspectRatio)
    }
}
