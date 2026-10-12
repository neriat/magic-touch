import Observation
import Synchronization
import TouchCore

/// UI state of the Playground mirror (docs/08 §2).
///
/// Only coarse state is observable: whether fingers are on the pad (it flips on transitions,
/// not per frame) and the header stats (refreshed twice a second). The canvas reads frames
/// from `source.hub.history` directly.
@MainActor
@Observable
public final class PlaygroundModel {
    /// Which device the mirror shows.
    public enum DeviceSelection: Hashable, Sendable {
        /// Every device, overlaid.
        case all
        /// One device.
        case device(UInt64)
    }

    /// How long after the last touch the mirror keeps animating (trails fade out first).
    public static let idleDelay: Duration = .milliseconds(600)
    /// How often the header stats refresh.
    public static let statsInterval: Duration = .milliseconds(500)

    /// The touch source.
    @ObservationIgnored public let source: any TouchSource
    /// Which device the mirror shows.
    public var selection: DeviceSelection = .all
    /// Whether fingers are on (or just left) the pad, so the canvas should animate.
    public private(set) var isLive = false
    /// Frame counters for the header.
    public private(set) var stats = FrameStats()

    @ObservationIgnored private nonisolated let liveFlag = Atomic<Bool>(false)

    /// Creates a model for `source`.
    public init(source: any TouchSource) {
        self.source = source
    }

    /// The devices drawn for the current selection.
    public var visibleDevices: [DeviceInfo] {
        switch selection {
        case .all:
            return source.devices
        case .device(let id):
            let match = source.devices.filter { $0.id == id }
            return match.isEmpty ? source.devices : match
        }
    }

    /// Watches frames and refreshes stats until the calling task is cancelled. Run it from the
    /// view's `.task`, so nothing runs while the Playground is not visible.
    public func run() async {
        let hub = source.hub
        await withDiscardingTaskGroup { group in
            group.addTask { [weak self] in
                for await frame in hub.frames() where !frame.touches.isEmpty {
                    guard let self else { return }
                    if !self.liveFlag.exchange(true, ordering: .acquiringAndReleasing) {
                        await self.setLive(true)
                    }
                }
            }
            group.addTask { [weak self] in
                while !Task.isCancelled {
                    await self?.refresh(now: .now)
                    try? await Task.sleep(for: Self.statsInterval)
                }
            }
        }
    }

    /// Recomputes the stats and stops animating once the pad has been idle for ``idleDelay``.
    func refresh(now: ContinuousClock.Instant) {
        let hub = source.hub
        let newStats: FrameStats
        switch selection {
        case .all: newStats = hub.combinedStats(now: now)
        case .device(let id): newStats = hub.stats(device: id, now: now)
        }
        if newStats != stats { stats = newStats }

        if isLive, hub.lastTouchAt.map({ $0.duration(to: now) > Self.idleDelay }) ?? true {
            liveFlag.store(false, ordering: .releasing)
            isLive = false
        }
    }

    private func setLive(_ live: Bool) {
        if isLive != live { isLive = live }
    }
}
