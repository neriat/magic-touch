import SwiftUI
import TouchCore

/// The Playground screen. M1 ships the live mirror only: a device picker, the fps and
/// dropped-frames header, the trackpad canvas and its display toggles (docs/08 §1–2).
public struct PlaygroundView: View {
    @State private var model: PlaygroundModel

    @AppStorage("playground.showGrid") private var showGrid = false
    @AppStorage("playground.showTrails") private var showTrails = true
    @AppStorage("playground.showVelocity") private var showVelocity = true
    @AppStorage("playground.showHover") private var showHover = false
    @AppStorage("playground.showIDs") private var showIDs = true

    /// Creates the Playground for `source`.
    public init(source: any TouchSource) {
        _model = State(initialValue: PlaygroundModel(source: source))
    }

    /// The view content.
    public var body: some View {
        VStack(spacing: 16) {
            header
            content
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 360)
        .navigationTitle(Text("Playground"))
        .task { await model.run() }
    }

    private var options: TrackpadCanvasOptions {
        TrackpadCanvasOptions(
            showGrid: showGrid, showTrails: showTrails, showVelocity: showVelocity, showHover: showHover,
            showIDs: showIDs)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Picker(selection: $model.selection) {
                Text("All Devices").tag(PlaygroundModel.DeviceSelection.all)
                ForEach(model.source.devices) { device in
                    Text(verbatim: device.name).tag(PlaygroundModel.DeviceSelection.device(device.id))
                }
            } label: {
                Text("Device")
            }
            .fixedSize()
            .disabled(model.source.devices.count < 2)

            Spacer()

            Text("\(Int(model.stats.framesPerSecond.rounded())) fps · \(model.stats.droppedFrames) dropped")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("playground.stats")
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.source.status {
        case .unavailable(let reason):
            ContentUnavailableView {
                Label("Touch Input Unavailable", systemImage: "hand.raised.slash")
            } description: {
                Text(verbatim: reason)
            }
        case .noDevices:
            ContentUnavailableView {
                Label("No Trackpad Found", systemImage: "rectangle.and.hand.point.up.left")
            } description: {
                Text("Connect a Magic Trackpad. It appears here automatically.")
            }
        case .running, .stopped:
            mirror
        }
    }

    private var mirror: some View {
        VStack(spacing: 12) {
            TrackpadCanvas(
                history: model.source.hub.history,
                devices: model.visibleDevices,
                options: options,
                isAnimating: model.isLive
            )
            .overlay {
                if !model.isLive {
                    Text("Touch the trackpad")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("playground.hint")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            toggles
        }
    }

    private var toggles: some View {
        GlassEffectContainer {
            HStack(spacing: 6) {
                Toggle(isOn: $showGrid) { Label("Grid", systemImage: "grid") }
                Toggle(isOn: $showTrails) { Label("Trails", systemImage: "scribble") }
                Toggle(isOn: $showVelocity) { Label("Velocity", systemImage: "arrow.up.right") }
                Toggle(isOn: $showHover) { Label("Hover", systemImage: "circle.dashed") }
                Toggle(isOn: $showIDs) { Label("IDs", systemImage: "number") }
            }
            .toggleStyle(.button)
            .labelStyle(.titleAndIcon)
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
        }
    }
}

#Preview("Playground · demo playback") {
    PlaygroundView(source: PreviewFixtures.demoSource())
        .frame(width: 720, height: 560)
}

#Preview("Playground · no trackpad") {
    PlaygroundView(source: PreviewFixtures.noDeviceSource())
        .frame(width: 720, height: 560)
}
