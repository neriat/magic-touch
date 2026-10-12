import SwiftUI
import TouchCore

/// The trackpad mirror: the pad, plus every finger with its ID, trail and velocity
/// (docs/07 §2, docs/08 §2).
///
/// It reads frames straight from a lock-protected ``FrameRingBuffer`` once per display frame
/// inside a `TimelineView(.animation)`, so live touches never go through SwiftUI observation.
/// Pass `isAnimating: false` while nothing is touching to stop redrawing (idle CPU ~0%).
public struct TrackpadCanvas: View {
    private let history: FrameRingBuffer
    private let devices: [DeviceInfo]
    private let options: TrackpadCanvasOptions
    private let isAnimating: Bool

    /// Creates a canvas.
    ///
    /// - Parameters:
    ///   - history: The recent frames, usually `source.hub.history`.
    ///   - devices: The devices to draw. With several, they are overlaid and each finger is
    ///     labelled with its device. The first device sets the aspect ratio.
    ///   - options: What to draw.
    ///   - isAnimating: Whether to redraw every display frame.
    public init(
        history: FrameRingBuffer,
        devices: [DeviceInfo],
        options: TrackpadCanvasOptions = TrackpadCanvasOptions(),
        isAnimating: Bool = true
    ) {
        self.history = history
        self.devices = devices
        self.options = options
        self.isAnimating = isAnimating
    }

    /// Width / height of the drawn pad.
    var aspectRatio: CGFloat {
        CGFloat(devices.first?.aspectRatio ?? DeviceInfo.fallbackAspectRatio)
    }

    /// The view content.
    public var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isAnimating)) { _ in
            Canvas(rendersAsynchronously: false) { context, size in
                draw(in: &context, size: size, now: .now)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .background {
            PadShape()
                .fill(
                    Color(nsColor: .controlBackgroundColor).shadow(.inner(color: .black.opacity(0.18), radius: 6, y: 1))
                )
        }
        .overlay {
            PadShape().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
        .clipShape(PadShape())
        .accessibilityElement()
        .accessibilityLabel(Text("Trackpad mirror"))
        .accessibilityAddTraits(.updatesFrequently)
    }

    // MARK: - Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize, now: ContinuousClock.Instant) {
        if options.showGrid {
            drawGrid(in: &context, size: size)
        }
        let labelDevices = devices.count > 1
        for device in devices {
            let recent = history.recent(device: device.id, within: Self.trailDuration, now: now)
            if options.showTrails {
                for trail in TouchTrail.trails(from: recent, now: now) {
                    drawTrail(trail, in: &context, size: size)
                }
            }
            // Only draw fingers from a fresh frame, so a stopped device leaves no ghosts.
            guard let latest = history.latest(device: device.id),
                latest.receivedAt.duration(to: now) < .milliseconds(500)
            else { continue }
            for touch in latest.frame.touches {
                drawFinger(touch, in: &context, size: size, deviceLabel: labelDevices ? device.name : nil)
            }
        }
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var path = Path()
        for step in 1..<10 {
            let fraction = CGFloat(step) / 10
            path.move(to: CGPoint(x: fraction * size.width, y: 0))
            path.addLine(to: CGPoint(x: fraction * size.width, y: size.height))
            path.move(to: CGPoint(x: 0, y: fraction * size.height))
            path.addLine(to: CGPoint(x: size.width, y: fraction * size.height))
        }
        context.stroke(path, with: .color(.primary.opacity(0.1)), lineWidth: 0.5)
    }

    private func drawTrail(_ trail: TouchTrail, in context: inout GraphicsContext, size: CGSize) {
        let color = TouchPalette.color(for: trail.id)
        for (from, to) in zip(trail.points, trail.points.dropFirst()) {
            var segment = Path()
            segment.move(to: Self.viewPoint(from.position, in: size))
            segment.addLine(to: Self.viewPoint(to.position, in: size))
            let opacity = max(0, 1 - to.age) * 0.6
            context.stroke(
                segment, with: .color(color.opacity(opacity)),
                style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawFinger(_ touch: TouchPoint, in context: inout GraphicsContext, size: CGSize, deviceLabel: String?)
    {
        let isHover = touch.phase == .hovering
        if isHover && !options.showHover { return }
        let center = Self.viewPoint(touch.position, in: size)
        let color = TouchPalette.color(for: touch.id)
        let opacity: Double = isHover ? 0.25 : (touch.phase == .ended ? 0.4 : 1)

        if options.showVelocity, !isHover, touch.phase != .ended {
            drawVelocity(touch, from: center, color: color, in: &context, size: size)
        }

        let axes = Self.fingerAxes(for: touch)
        var finger = context
        finger.translateBy(x: center.x, y: center.y)
        finger.rotate(by: .radians(-Double(touch.angle)))  // the view's y axis points down
        let ellipse = Path(
            ellipseIn: CGRect(x: -axes.width / 2, y: -axes.height / 2, width: axes.width, height: axes.height))
        finger.fill(ellipse, with: .color(color.opacity(0.75 * opacity)))
        finger.stroke(
            ellipse, with: .color(.white.opacity(0.9 * opacity)), lineWidth: touch.phase == .began ? 3 : 1.5)

        if options.showIDs {
            context.draw(
                Text(verbatim: "\(touch.id)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white.opacity(opacity)),
                at: center)
        }
        if let deviceLabel {
            context.draw(
                Text(verbatim: deviceLabel).font(.caption2).foregroundStyle(.secondary),
                at: CGPoint(x: center.x, y: center.y + axes.height / 2 + 8))
        }
    }

    private func drawVelocity(
        _ touch: TouchPoint, from center: CGPoint, color: Color, in context: inout GraphicsContext, size: CGSize
    ) {
        let speed = (touch.velocity * touch.velocity).sum().squareRoot()
        guard speed > Self.velocityArrowThreshold else { return }
        // Show where the finger would be in 150 ms.
        let vector = Self.viewVector(touch.velocity * 0.15, in: size)
        let tip = CGPoint(x: center.x + vector.dx, y: center.y + vector.dy)
        var arrow = Path()
        arrow.move(to: center)
        arrow.addLine(to: tip)
        let angle = atan2(vector.dy, vector.dx)
        let head: CGFloat = 8
        for offset in [CGFloat.pi * 0.8, -CGFloat.pi * 0.8] {
            arrow.move(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x + head * cos(angle + offset), y: tip.y + head * sin(angle + offset)))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}

/// The pad outline: a rounded rectangle with a corner radius of 4% of its width.
struct PadShape: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: inset, dy: inset)
        let radius = max(0, rect.width * TrackpadCanvas.cornerRadiusFraction - inset)
        return Path(roundedRect: insetRect, cornerRadius: radius, style: .continuous)
    }

    func inset(by amount: CGFloat) -> PadShape {
        PadShape(inset: inset + amount)
    }
}

#Preview("Demo playback") {
    @Previewable @State var source = FakeTouchSource.demo()
    TrackpadCanvas(
        history: source.hub.history,
        devices: source.devices,
        options: TrackpadCanvasOptions(showGrid: true)
    )
    .padding()
    .frame(width: 520)
    .onAppear { source.start() }
}
