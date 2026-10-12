import Synchronization

/// A fixed-capacity FIFO that overwrites its oldest element when full.
///
/// Not thread-safe on its own; ``FrameRingBuffer`` wraps it in a `Mutex`.
public struct RingBuffer<Element> {
    /// The maximum number of elements kept.
    public let capacity: Int
    private var storage: [Element?]
    private var head = 0  // index of the oldest element
    /// The number of elements currently stored.
    public private(set) var count = 0
    /// How many elements were overwritten because the buffer was full.
    public private(set) var overwrittenCount = 0

    /// Creates an empty buffer that holds at most `capacity` elements.
    public init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    /// Whether the buffer is empty.
    public var isEmpty: Bool { count == 0 }  // swiftlint:disable:this empty_count

    /// Appends `element`. When the buffer is full, the oldest element is overwritten and returned.
    @discardableResult
    public mutating func append(_ element: Element) -> Element? {
        if count < capacity {
            storage[(head + count) % capacity] = element
            count += 1
            return nil
        }
        let evicted = storage[head]
        storage[head] = element
        head = (head + 1) % capacity
        overwrittenCount += 1
        return evicted
    }

    /// The newest element.
    public var last: Element? {
        isEmpty ? nil : storage[(head + count - 1) % capacity]
    }

    /// The oldest element.
    public var first: Element? {
        isEmpty ? nil : storage[head]
    }

    /// All elements, oldest first.
    public var elements: [Element] {
        (0..<count).compactMap { storage[(head + $0) % capacity] }
    }

    /// The newest elements that satisfy `isIncluded`, scanning backwards from the newest and
    /// stopping at the first element that does not. Returned oldest first.
    public func suffix(while isIncluded: (Element) -> Bool) -> [Element] {
        var result: [Element] = []
        var index = count - 1
        while index >= 0, let element = storage[(head + index) % capacity], isIncluded(element) {
            result.append(element)
            index -= 1
        }
        return result.reversed()
    }

    /// Removes every element. The overwrite counter is kept.
    public mutating func removeAll() {
        storage = Array(repeating: nil, count: capacity)
        head = 0
        count = 0
    }
}

extension RingBuffer: Sendable where Element: Sendable {}

/// A frame plus the time it arrived in the process.
public struct ReceivedFrame: Sendable, Hashable {
    /// The frame.
    public var frame: TouchFrame
    /// When the frame was received, on the continuous clock.
    public var receivedAt: ContinuousClock.Instant

    /// Creates a received frame.
    public init(frame: TouchFrame, receivedAt: ContinuousClock.Instant) {
        self.frame = frame
        self.receivedAt = receivedAt
    }
}

/// The recent frames of every device, lock-protected (docs/02 §4).
///
/// The MultitouchSupport callback appends to it, and visualizers read it once per display
/// frame without going through SwiftUI observation. Each device keeps the newest
/// ``capacityPerDevice`` frames; older ones are overwritten.
public final class FrameRingBuffer: Sendable {
    /// The number of frames kept per device.
    public let capacityPerDevice: Int
    private let buffers: Mutex<[UInt64: RingBuffer<ReceivedFrame>]>

    /// Creates an empty buffer.
    public init(capacityPerDevice: Int = 256) {
        self.capacityPerDevice = capacityPerDevice
        self.buffers = Mutex([:])
    }

    /// Appends a frame to its device's buffer.
    public func append(_ frame: TouchFrame, receivedAt: ContinuousClock.Instant = .now) {
        let received = ReceivedFrame(frame: frame, receivedAt: receivedAt)
        let capacity = capacityPerDevice
        buffers.withLock { buffers in
            _ = buffers[frame.deviceID, default: RingBuffer(capacity: capacity)].append(received)
        }
    }

    /// The IDs of the devices that have frames.
    public var deviceIDs: [UInt64] {
        buffers.withLock { Array($0.keys).sorted() }
    }

    /// The newest frame of `deviceID`.
    public func latest(device deviceID: UInt64) -> ReceivedFrame? {
        buffers.withLock { $0[deviceID]?.last }
    }

    /// All frames of `deviceID`, oldest first.
    public func frames(device deviceID: UInt64) -> [ReceivedFrame] {
        buffers.withLock { $0[deviceID]?.elements ?? [] }
    }

    /// The frames of `deviceID` received within `window` before `now`, oldest first.
    public func recent(
        device deviceID: UInt64,
        within window: Duration,
        now: ContinuousClock.Instant = .now
    ) -> [ReceivedFrame] {
        let cutoff = now - window
        return buffers.withLock { buffers in
            buffers[deviceID]?.suffix { $0.receivedAt >= cutoff } ?? []
        }
    }

    /// How many frames of `deviceID` were overwritten because its buffer was full.
    public func overwrittenCount(device deviceID: UInt64) -> Int {
        buffers.withLock { $0[deviceID]?.overwrittenCount ?? 0 }
    }

    /// Removes the frames of one device, or of every device when `deviceID` is nil.
    public func removeAll(device deviceID: UInt64? = nil) {
        buffers.withLock { buffers in
            if let deviceID {
                buffers[deviceID]?.removeAll()
            } else {
                buffers.removeAll()
            }
        }
    }
}
