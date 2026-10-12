import Testing

@testable import TouchCore

@Suite struct RingBufferTests {
    @Test func keepsElementsInOrderBelowCapacity() {
        var buffer = RingBuffer<Int>(capacity: 4)
        for value in 1...3 { buffer.append(value) }
        #expect(buffer.elements == [1, 2, 3])
        #expect(buffer.count == 3)
        #expect(buffer.first == 1)
        #expect(buffer.last == 3)
        #expect(buffer.overwrittenCount == 0)
    }

    @Test func overwritesTheOldestWhenFull() {
        var buffer = RingBuffer<Int>(capacity: 3)
        #expect(buffer.append(1) == nil)
        #expect(buffer.append(2) == nil)
        #expect(buffer.append(3) == nil)
        #expect(buffer.append(4) == 1)
        #expect(buffer.append(5) == 2)
        #expect(buffer.elements == [3, 4, 5])
        #expect(buffer.count == 3)
        #expect(buffer.overwrittenCount == 2)
        #expect(buffer.first == 3)
        #expect(buffer.last == 5)
    }

    @Test func wrapsManyTimes() {
        var buffer = RingBuffer<Int>(capacity: 5)
        for value in 0..<1_003 { buffer.append(value) }
        #expect(buffer.elements == [998, 999, 1_000, 1_001, 1_002])
        #expect(buffer.overwrittenCount == 998)
    }

    @Test func suffixStopsAtTheFirstMismatch() {
        var buffer = RingBuffer<Int>(capacity: 4)
        for value in [5, 1, 6, 7, 8] { buffer.append(value) }  // holds 1, 6, 7, 8
        #expect(buffer.suffix { $0 > 5 } == [6, 7, 8])
        #expect(buffer.suffix { $0 > 100 }.isEmpty)
    }

    @Test func removeAllKeepsTheOverwriteCounter() {
        var buffer = RingBuffer<Int>(capacity: 2)
        for value in 0..<5 { buffer.append(value) }
        buffer.removeAll()
        #expect(buffer.isEmpty)
        #expect(buffer.elements.isEmpty)
        #expect(buffer.overwrittenCount == 3)
        buffer.append(9)
        #expect(buffer.elements == [9])
    }
}

@Suite struct FrameRingBufferTests {
    private func frame(device: UInt64 = 1, number: Int32) -> TouchFrame {
        TouchFrame(deviceID: device, timestamp: Double(number) / 120, frameNumber: number, touches: [])
    }

    @Test func holds256FramesPerDeviceAndDropsTheOldest() {
        let buffer = FrameRingBuffer()
        #expect(buffer.capacityPerDevice == 256)
        for number in 0..<300 {
            buffer.append(frame(number: Int32(number)))
        }
        let frames = buffer.frames(device: 1)
        #expect(frames.count == 256)
        #expect(frames.first?.frame.frameNumber == 44)
        #expect(frames.last?.frame.frameNumber == 299)
        #expect(buffer.overwrittenCount(device: 1) == 44)
        #expect(buffer.latest(device: 1)?.frame.frameNumber == 299)
    }

    @Test func keepsDevicesSeparate() {
        let buffer = FrameRingBuffer(capacityPerDevice: 2)
        for number in 0..<3 {
            buffer.append(frame(device: 1, number: Int32(number)))
        }
        buffer.append(frame(device: 2, number: 7))
        #expect(buffer.deviceIDs == [1, 2])
        #expect(buffer.frames(device: 1).map(\.frame.frameNumber) == [1, 2])
        #expect(buffer.frames(device: 2).map(\.frame.frameNumber) == [7])
        #expect(buffer.overwrittenCount(device: 2) == 0)
        buffer.removeAll(device: 1)
        #expect(buffer.frames(device: 1).isEmpty)
        #expect(buffer.frames(device: 2).count == 1)
    }

    @Test func recentReturnsOnlyFramesInsideTheWindow() {
        let buffer = FrameRingBuffer()
        let start = ContinuousClock.now
        for number in 0..<10 {
            buffer.append(frame(number: Int32(number)), receivedAt: start + .milliseconds(100 * number))
        }
        let now = start + .milliseconds(900)
        let recent = buffer.recent(device: 1, within: .milliseconds(300), now: now)
        #expect(recent.map(\.frame.frameNumber) == [6, 7, 8, 9])
        #expect(buffer.recent(device: 42, within: .seconds(1), now: now).isEmpty)
    }
}
