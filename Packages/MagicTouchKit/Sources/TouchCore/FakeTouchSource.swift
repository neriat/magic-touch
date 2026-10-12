import Foundation
import Observation

/// A ``TouchSource`` that plays back a `.mtrec` recording instead of reading hardware.
///
/// Used by SwiftUI previews, the app's `--uitest` mode and unit tests (docs/10 §9).
@MainActor
@Observable
public final class FakeTouchSource: TouchSource {
    /// The devices of the recording.
    public private(set) var devices: [DeviceInfo]
    /// `.running` while started.
    public private(set) var status: TouchSourceStatus = .stopped
    /// Whether frames are being played back.
    public private(set) var isPlaying = false

    /// Every played-back frame.
    public nonisolated let hub: FrameHub

    /// The recording being played.
    @ObservationIgnored public let recording: MTRecording
    @ObservationIgnored private let loops: Bool
    @ObservationIgnored private let autoplay: Bool
    @ObservationIgnored private var playback: Task<Void, Never>?

    /// Creates a source.
    ///
    /// - Parameters:
    ///   - recording: The frames to play.
    ///   - devices: The devices to report. Defaults to the recording's device; pass `[]` to
    ///     simulate "no trackpad found".
    ///   - loops: Whether to start over at the end.
    ///   - autoplay: Whether ``start()`` begins playback. When false, call ``play()``.
    ///   - hub: The hub that receives the frames.
    public init(
        recording: MTRecording,
        devices: [DeviceInfo]? = nil,
        loops: Bool = true,
        autoplay: Bool = true,
        hub: FrameHub = FrameHub()
    ) {
        self.recording = recording
        self.loops = loops
        self.autoplay = autoplay
        self.hub = hub
        let header = recording.header
        self.devices =
            devices ?? [
                DeviceInfo(
                    id: header.device.id,
                    name: header.device.builtIn ? "Built-in Trackpad" : "Magic Trackpad",
                    isBuiltIn: header.device.builtIn,
                    surfaceSizeMM: header.device.sizeMM
                )
            ]
    }

    /// A source that plays the bundled demo recording (a two-finger slide on the right edge,
    /// a three-finger tap and a one-finger circle).
    public static func demo(loops: Bool = true, autoplay: Bool = true) -> FakeTouchSource {
        let recording = (try? Self.demoRecording()) ?? Self.emptyRecording
        return FakeTouchSource(recording: recording, loops: loops, autoplay: autoplay)
    }

    /// Loads the bundled demo recording.
    public nonisolated static func demoRecording() throws -> MTRecording {
        guard let url = Bundle.module.url(forResource: "Demo", withExtension: "mtrec") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try MTRecReader.read(contentsOf: url)
    }

    /// A recording with no frames, on a 16:10 built-in trackpad.
    public nonisolated static let emptyRecording = MTRecording(
        header: MTRecHeader(app: "preview", device: MTRecDevice(id: 1, builtIn: true, sizeMM: [160, 100])),
        frames: [],
        footer: MTRecFooter(frames: 0, duration: 0)
    )

    /// Marks the source running and, with autoplay, starts playback.
    public func start() {
        status = devices.isEmpty ? .noDevices : .running
        for index in devices.indices { devices[index].isRunning = true }
        if autoplay { play() }
    }

    /// Stops playback.
    public func stop() {
        pause()
        status = .stopped
        for index in devices.indices { devices[index].isRunning = false }
    }

    /// Starts (or resumes from the beginning) real-time playback.
    public func play() {
        guard playback == nil, !recording.frames.isEmpty else { return }
        isPlaying = true
        let frames = recording.frames
        let loops = self.loops
        let hub = self.hub
        playback = Task.detached(priority: .userInitiated) { [weak self] in
            await Self.run(frames: frames, loops: loops, hub: hub)
            await MainActor.run { self?.playbackFinished() }
        }
    }

    /// Pauses playback.
    public func pause() {
        playback?.cancel()
        playback = nil
        isPlaying = false
    }

    /// Pushes every frame into the hub immediately, without timing. For tests.
    public func deliverAll() {
        for frame in recording.frames {
            hub.receive(frame)
        }
    }

    private func playbackFinished() {
        playback = nil
        isPlaying = false
    }

    /// Plays `frames` in real time, re-stamping timestamps so they stay monotonic across loops.
    private nonisolated static func run(frames: [TouchFrame], loops: Bool, hub: FrameHub) async {
        guard let first = frames.first, let last = frames.last else { return }
        let gap = 0.5  // seconds of silence between loops
        let length = last.timestamp - first.timestamp + gap
        let clock = ContinuousClock()
        var loopIndex = 0
        repeat {
            let loopStart = clock.now
            for frame in frames {
                let offset = frame.timestamp - first.timestamp
                do {
                    try await clock.sleep(until: loopStart + .seconds(offset))
                } catch {
                    return
                }
                var stamped = frame
                stamped.timestamp += Double(loopIndex) * length
                hub.receive(stamped)
            }
            loopIndex += 1
            if loops {
                do {
                    try await clock.sleep(for: .seconds(gap))
                } catch {
                    return
                }
            }
        } while loops && !Task.isCancelled
    }
}
