import Synchronization

/// Receives frames from a touch device (docs/03 §3).
///
/// `receive(_:)` is called on the MultitouchSupport callback thread. Implementations must
/// return quickly: no blocking, no logging, no actor hops.
public protocol FrameSink: AnyObject, Sendable {
    /// Called once per device frame, including empty frames.
    func receive(_ frame: TouchFrame)
}

/// Per-device frame counters.
public struct FrameStats: Sendable, Hashable {
    /// Frames received since the hub was created.
    public var totalFrames: Int = 0
    /// Frames dropped because a subscriber fell behind (docs/02 §4).
    public var droppedFrames: Int = 0
    /// The measured frame rate over the last second; 0 when the device is idle.
    public var framesPerSecond: Double = 0

    /// Creates empty stats.
    public init(totalFrames: Int = 0, droppedFrames: Int = 0, framesPerSecond: Double = 0) {
        self.totalFrames = totalFrames
        self.droppedFrames = droppedFrames
        self.framesPerSecond = framesPerSecond
    }
}

/// Fans frames out from the device callbacks to every subscriber (docs/02 §4).
///
/// The hub is the ``FrameSink`` of every device. For each frame it:
/// 1. appends to ``history``, the lock-protected ``FrameRingBuffer`` that visualizers read,
/// 2. updates the per-device counters, and
/// 3. yields to each subscriber's `AsyncStream`, which buffers the newest 256 frames. When a
///    subscriber falls behind, the oldest frames are dropped and the dropped counter increments.
public final class FrameHub: FrameSink {
    /// How many frames each subscriber's stream buffers before dropping the oldest.
    public static let subscriberBufferSize = 256

    /// The recent frames of every device, for visualizers.
    public let history: FrameRingBuffer

    private struct DeviceCounters {
        var stats = FrameStats()
        var windowStart: ContinuousClock.Instant?
        var windowCount = 0
        var lastFrameAt: ContinuousClock.Instant?
    }

    private struct State {
        var subscribers: [Int: AsyncStream<TouchFrame>.Continuation] = [:]
        var nextToken = 0
        var counters: [UInt64: DeviceCounters] = [:]
        var lastTouchAt: ContinuousClock.Instant?
    }

    private let state = Mutex(State())

    /// Creates a hub.
    public init(historyCapacityPerDevice: Int = 256) {
        history = FrameRingBuffer(capacityPerDevice: historyCapacityPerDevice)
    }

    /// Publishes a frame. Called on the device callback thread.
    public func receive(_ frame: TouchFrame) {
        receive(frame, at: .now)
    }

    /// Publishes a frame that arrived at `now`. Exposed for tests and playback.
    public func receive(_ frame: TouchFrame, at now: ContinuousClock.Instant) {
        history.append(frame, receivedAt: now)
        state.withLock { state in
            var counters = state.counters[frame.deviceID] ?? DeviceCounters()
            counters.stats.totalFrames += 1
            counters.lastFrameAt = now
            if let start = counters.windowStart {
                counters.windowCount += 1
                let elapsed = start.duration(to: now)
                if elapsed >= .seconds(1) {
                    counters.stats.framesPerSecond = Double(counters.windowCount) / elapsed.seconds
                    counters.windowStart = now
                    counters.windowCount = 0
                }
            } else {
                counters.windowStart = now
                counters.windowCount = 0
            }
            if !frame.touches.isEmpty {
                state.lastTouchAt = now
            }
            for continuation in state.subscribers.values {
                if case .dropped = continuation.yield(frame) {
                    counters.stats.droppedFrames += 1
                }
            }
            state.counters[frame.deviceID] = counters
        }
    }

    /// A new stream of every frame from every device, starting now.
    ///
    /// Each call creates an independent subscription. Cancel the consuming task (or drop the
    /// stream) to unsubscribe.
    public func frames() -> AsyncStream<TouchFrame> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: TouchFrame.self,
            bufferingPolicy: .bufferingNewest(Self.subscriberBufferSize)
        )
        let token = state.withLock { state in
            let token = state.nextToken
            state.nextToken += 1
            state.subscribers[token] = continuation
            return token
        }
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.subscribers.removeValue(forKey: token) }
        }
        return stream
    }

    /// The number of active subscribers.
    public var subscriberCount: Int {
        state.withLock { $0.subscribers.count }
    }

    /// The counters of `deviceID`. The frame rate reads 0 once the device has been silent for
    /// a second.
    public func stats(device deviceID: UInt64, now: ContinuousClock.Instant = .now) -> FrameStats {
        state.withLock { state in
            guard let counters = state.counters[deviceID] else { return FrameStats() }
            var stats = counters.stats
            if let start = counters.windowStart, start.duration(to: now) > .seconds(1) {
                // The window has not closed recently: fewer frames than usual arrived.
                let elapsed = start.duration(to: now).seconds
                stats.framesPerSecond = elapsed > 2 ? 0 : Double(counters.windowCount) / elapsed
            }
            return stats
        }
    }

    /// The counters of every device combined, with the highest frame rate.
    public func combinedStats(now: ContinuousClock.Instant = .now) -> FrameStats {
        let ids = state.withLock { Array($0.counters.keys) }
        return ids.reduce(into: FrameStats()) { total, id in
            let stats = stats(device: id, now: now)
            total.totalFrames += stats.totalFrames
            total.droppedFrames += stats.droppedFrames
            total.framesPerSecond = max(total.framesPerSecond, stats.framesPerSecond)
        }
    }

    /// When the last frame with at least one touch arrived, on any device.
    public var lastTouchAt: ContinuousClock.Instant? {
        state.withLock { $0.lastTouchAt }
    }

    /// When the last frame of `deviceID` arrived.
    public func lastFrameAt(device deviceID: UInt64) -> ContinuousClock.Instant? {
        state.withLock { $0.counters[deviceID]?.lastFrameAt }
    }
}

extension Duration {
    /// The duration in seconds, as a `Double`.
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
