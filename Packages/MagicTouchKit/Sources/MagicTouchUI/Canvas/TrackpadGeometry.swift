import CoreGraphics
import SwiftUI
import TouchCore

/// Options for what ``TrackpadCanvas`` draws. The Playground persists them with `@AppStorage`.
public struct TrackpadCanvasOptions: Sendable, Hashable {
    /// A faint 10% grid.
    public var showGrid = false
    /// 300 ms fading trails behind each finger.
    public var showTrails = true
    /// Velocity arrows when a finger moves faster than 0.2 units/s.
    public var showVelocity = true
    /// Hovering contacts at 25% opacity.
    public var showHover = false
    /// Contact IDs inside each finger.
    public var showIDs = true

    /// Creates options.
    public init(
        showGrid: Bool = false,
        showTrails: Bool = true,
        showVelocity: Bool = true,
        showHover: Bool = false,
        showIDs: Bool = true
    ) {
        self.showGrid = showGrid
        self.showTrails = showTrails
        self.showVelocity = showVelocity
        self.showHover = showHover
        self.showIDs = showIDs
    }
}

extension TrackpadCanvas {
    /// How long trails last.
    public nonisolated static let trailDuration: Duration = .milliseconds(300)
    /// The speed (normalized units per second) above which a velocity arrow is drawn.
    public nonisolated static let velocityArrowThreshold: Float = 0.2
    /// Pad corner radius as a fraction of its width.
    public nonisolated static let cornerRadiusFraction: CGFloat = 0.04
    /// The range of finger diameters, in points.
    public nonisolated static let fingerDiameterRange: ClosedRange<CGFloat> = 18...44

    /// Converts a normalized trackpad position (origin bottom-left, y up; docs/03 §4) into a
    /// view point (origin top-left, y down).
    ///
    /// This is the **one** place where the y axis is flipped.
    public nonisolated static func viewPoint(_ point: SIMD2<Float>, in size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(point.x) * size.width, y: (1 - CGFloat(point.y)) * size.height)
    }

    /// Converts a normalized velocity into a view-space vector (y flipped).
    public nonisolated static func viewVector(_ vector: SIMD2<Float>, in size: CGSize) -> CGVector {
        CGVector(dx: CGFloat(vector.x) * size.width, dy: -CGFloat(vector.y) * size.height)
    }

    /// The diameter of a finger, proportional to its contact size, clamped to 18–44 pt.
    public nonisolated static func fingerDiameter(forSize size: Float) -> CGFloat {
        let range = fingerDiameterRange
        let fraction = min(max(CGFloat(size) / 1.5, 0), 1)
        return range.lowerBound + (range.upperBound - range.lowerBound) * fraction
    }

    /// The finger's ellipse axes in points: the major axis gets the size-based diameter and the
    /// minor axis keeps the reported proportion. Circles when the axes are unknown.
    public nonisolated static func fingerAxes(for touch: TouchPoint) -> CGSize {
        let diameter = fingerDiameter(forSize: touch.size)
        guard touch.majorAxis > 0, touch.minorAxis > 0 else { return CGSize(width: diameter, height: diameter) }
        let ratio = min(CGFloat(touch.minorAxis / touch.majorAxis), 1)
        return CGSize(width: diameter, height: max(diameter * ratio, fingerDiameterRange.lowerBound * 0.75))
    }
}

/// The 10-color finger palette (docs/07 §2), chosen by `id % 10`.
public enum TouchPalette {
    /// The palette colors.
    public static let colors: [Color] = [
        .blue, .orange, .green, .pink, .purple, .teal, .yellow, .red, .indigo, .mint,
    ]

    /// The palette index of a contact ID.
    public static func index(for id: Int32) -> Int {
        Int(id.magnitude % UInt32(colors.count))
    }

    /// The color of a contact ID.
    public static func color(for id: Int32) -> Color {
        colors[index(for: id)]
    }
}

/// A finger's recent path, for trails.
public struct TouchTrail: Sendable, Equatable {
    /// One trail point.
    public struct Point: Sendable, Equatable {
        /// The normalized position.
        public var position: SIMD2<Float>
        /// How old this point is, from 0 (now) to 1 (about to disappear).
        public var age: Double
    }

    /// The contact ID.
    public var id: Int32
    /// The points, oldest first.
    public var points: [Point]

    /// Builds one trail per contact from frames, keeping points younger than `window`.
    ///
    /// Hovering contacts are skipped; a lifted finger keeps its trail until it fades.
    public static func trails(
        from frames: [ReceivedFrame],
        now: ContinuousClock.Instant,
        window: Duration = TrackpadCanvas.trailDuration
    ) -> [TouchTrail] {
        let windowSeconds = Double(window.components.seconds) + Double(window.components.attoseconds) / 1e18
        guard windowSeconds > 0 else { return [] }
        var byID: [Int32: [Point]] = [:]
        for received in frames {
            let elapsed = received.receivedAt.duration(to: now)
            let age =
                (Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18) / windowSeconds
            guard age >= 0, age <= 1 else { continue }
            for touch in received.frame.touches where touch.phase != .hovering {
                byID[touch.id, default: []].append(Point(position: touch.position, age: age))
            }
        }
        return byID.keys.sorted().compactMap { id in
            guard let points = byID[id], points.count >= 2 else { return nil }
            return TouchTrail(id: id, points: points)
        }
    }
}
