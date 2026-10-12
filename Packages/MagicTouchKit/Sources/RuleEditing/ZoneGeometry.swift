import ConfigModel
import CoreGraphics
import Foundation

/// A point on the trackpad in normalized coordinates: x and y in 0…1, origin bottom-left, the
/// convention of touch positions and zones (docs/03 §4).
public struct NormPoint: Sendable, Hashable {
    /// From the left edge.
    public var x: Double
    /// From the bottom edge.
    public var y: Double

    /// Creates a point.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The point moved inside the pad.
    public var clamped: NormPoint {
        NormPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

/// The one place that converts between normalized pad coordinates and a view's coordinates
/// (docs/03 §4): SwiftUI's origin is top-left, the pad's is bottom-left, so y is flipped.
public struct CanvasMapping: Sendable, Hashable {
    /// The size of the pad in the view, in points.
    public var size: CGSize

    /// Creates a mapping for a pad drawn at `size`.
    public init(size: CGSize) {
        self.size = size
    }

    /// The view point of a normalized point.
    public func viewPoint(_ point: NormPoint) -> CGPoint {
        CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
    }

    /// The normalized point of a view point (not clamped; points outside the pad map outside
    /// 0…1).
    public func normPoint(_ point: CGPoint) -> NormPoint {
        guard size.width > 0, size.height > 0 else { return NormPoint(x: 0, y: 0) }
        return NormPoint(x: point.x / size.width, y: 1 - point.y / size.height)
    }

    /// The view rectangle of a zone rectangle: its top edge in the view is the zone's `maxY`.
    public func viewRect(_ rect: NormRect) -> CGRect {
        CGRect(
            x: rect.x * size.width, y: (1 - rect.maxY) * size.height,
            width: rect.width * size.width, height: rect.height * size.height)
    }

    /// The zone rectangle of a view rectangle.
    public func normRect(_ rect: CGRect) -> NormRect {
        guard size.width > 0, size.height > 0 else { return NormRect(x: 0, y: 0, width: 0, height: 0) }
        let rect = rect.standardized
        return NormRect(
            x: rect.minX / size.width, y: 1 - rect.maxY / size.height,
            width: rect.width / size.width, height: rect.height / size.height)
    }

    /// A drag translation in view points as a normalized offset (y flipped).
    public func normOffset(_ translation: CGSize) -> (dx: Double, dy: Double) {
        guard size.width > 0, size.height > 0 else { return (0, 0) }
        return (translation.width / size.width, -translation.height / size.height)
    }
}

/// The shape of the drawn pad (docs/07 §2).
public enum PadShape {
    /// The aspect ratio used when the device does not report its size: 16:10.
    public static let defaultAspectRatio = 1.6

    /// Width ÷ height from the device's surface size in millimetres, or 16:10.
    public static func aspectRatio(surfaceSizeMM: SIMD2<Float>?) -> Double {
        guard let size = surfaceSizeMM, size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else {
            return defaultAspectRatio
        }
        let ratio = Double(size.x / size.y)
        // A device that reports something absurd is drawn at the default ratio.
        return (0.5...4).contains(ratio) ? ratio : defaultAspectRatio
    }

    /// The pad's corner radius: 4% of its width.
    public static func cornerRadius(width: Double) -> Double {
        width * 0.04
    }

    /// The positions of the faint grid lines (every 10%), between the borders.
    public static let gridLines: [Double] = (1...9).map { Double($0) / 10 }
}

/// One of the 8 resize handles of a zone (docs/07 §4).
public enum ZoneHandle: String, Sendable, CaseIterable, Hashable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    /// Whether dragging the handle moves the zone's left edge.
    public var movesMinX: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    /// Whether dragging the handle moves the zone's right edge.
    public var movesMaxX: Bool { [.topRight, .right, .bottomRight].contains(self) }
    /// Whether dragging the handle moves the zone's bottom edge (`y`).
    public var movesMinY: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }
    /// Whether dragging the handle moves the zone's top edge (`y + height`).
    public var movesMaxY: Bool { [.topLeft, .top, .topRight].contains(self) }

    /// Where the handle sits on `rect`.
    public func point(on rect: NormRect) -> NormPoint {
        let x = movesMinX ? rect.x : movesMaxX ? rect.maxX : rect.x + rect.width / 2
        let y = movesMinY ? rect.y : movesMaxY ? rect.maxY : rect.y + rect.height / 2
        return NormPoint(x: x, y: y)
    }
}

/// What is under the pointer on the zone canvas.
public enum CanvasHit: Sendable, Hashable {
    /// A resize handle of the selected zone.
    case handle(UUID, ZoneHandle)
    /// The inside of a zone.
    case zone(UUID)
    /// The empty pad (or a point outside it).
    case empty
}

/// Draw order and hit-testing of zones on the canvas.
public enum ZoneHitTesting {
    /// The order zones are drawn in: larger zones first so smaller ones stay visible and
    /// clickable on top, and the selected zone last.
    public static func drawOrder(_ zones: [Zone], selected: UUID?) -> [Zone] {
        let sorted = zones.enumerated().sorted { lhs, rhs in
            if lhs.element.rect.area != rhs.element.rect.area { return lhs.element.rect.area > rhs.element.rect.area }
            return lhs.offset < rhs.offset
        }.map(\.element)
        guard let selected, let index = sorted.firstIndex(where: { $0.id == selected }) else { return sorted }
        var ordered = sorted
        ordered.append(ordered.remove(at: index))
        return ordered
    }

    /// The zones (in `drawOrder`) whose label goes in the bottom-left corner because a zone drawn
    /// above covers their top-left corner (Left Edge under Top Edge, for example).
    public static func labelsAtBottom(_ drawOrder: [Zone]) -> Set<UUID> {
        var result: Set<UUID> = []
        for (index, zone) in drawOrder.enumerated() {
            let corner = (x: zone.rect.x + 0.01, y: zone.rect.maxY - 0.01)
            let covered = drawOrder[(index + 1)...].contains { above in
                corner.x >= above.rect.x && corner.x <= above.rect.maxX && corner.y >= above.rect.y
                    && corner.y <= above.rect.maxY
            }
            if covered { result.insert(zone.id) }
        }
        return result
    }

    /// What lies under `point` (in view coordinates): the selected zone's handles first (within
    /// `handleRadius` points), then the topmost zone that contains the point.
    public static func hit(
        at point: CGPoint, zones: [Zone], selected: UUID?, mapping: CanvasMapping, handleRadius: Double = 8
    ) -> CanvasHit {
        if let selected, let zone = zones.first(where: { $0.id == selected }) {
            let nearest = ZoneHandle.allCases.map { handle in
                (handle, distance(mapping.viewPoint(handle.point(on: zone.rect)), point))
            }.min { $0.1 < $1.1 }
            if let nearest, nearest.1 <= handleRadius { return .handle(zone.id, nearest.0) }
        }
        for zone in drawOrder(zones, selected: selected).reversed() where mapping.viewRect(zone.rect).contains(point) {
            return .zone(zone.id)
        }
        return .empty
    }

    private static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}

/// How zone edges snap while drawing (docs/07 §4): to other zones' edges and the pad's border
/// when close, else to a 5% grid. Turned off, values pass through unchanged.
public struct ZoneSnapping: Sendable, Hashable {
    /// Whether snapping is on.
    public var enabled: Bool
    /// The grid step.
    public var grid: Double
    /// How close (in normalized units) an edge must be to snap to another edge.
    public var tolerance: Double
    /// The vertical lines to snap to: the pad's border and other zones' left and right edges.
    public var xTargets: [Double]
    /// The horizontal lines to snap to: the pad's border and other zones' bottom and top edges.
    public var yTargets: [Double]

    /// Snapping against `others` (the zones that are not being edited).
    public init(enabled: Bool, others: [NormRect] = [], grid: Double = 0.05, tolerance: Double = 0.015) {
        self.enabled = enabled
        self.grid = grid
        self.tolerance = tolerance
        xTargets = [0, 1] + others.flatMap { [$0.x, $0.maxX] }
        yTargets = [0, 1] + others.flatMap { [$0.y, $0.maxY] }
    }

    /// No snapping.
    public static let off = ZoneSnapping(enabled: false)

    /// `value` snapped as a vertical edge.
    public func snapX(_ value: Double) -> Double { snap(value, targets: xTargets) }
    /// `value` snapped as a horizontal edge.
    public func snapY(_ value: Double) -> Double { snap(value, targets: yTargets) }

    func snap(_ value: Double, targets: [Double]) -> Double {
        guard enabled else { return value }
        if let target = targets.min(by: { abs($0 - value) < abs($1 - value) }), abs(target - value) <= tolerance {
            return target
        }
        return (value / grid).rounded() * grid
    }

    /// The shift that snaps the best of `edges` (moving together): the smallest move to another
    /// edge within the tolerance, else the move that puts the first edge on the grid.
    func shift(_ edges: [Double], targets: [Double]) -> Double {
        guard enabled, let first = edges.first else { return 0 }
        let candidates = edges.flatMap { edge in targets.map { $0 - edge } }.filter { abs($0) <= tolerance }
        if let best = candidates.min(by: { abs($0) < abs($1) }) { return best }
        return (first / grid).rounded() * grid - first
    }
}

/// The math of drawing, moving, resizing and nudging zones (docs/07 §4). Every result lies in
/// the pad and is at least ``minimumSize`` on each side.
public enum ZoneDragMath {
    /// The smallest zone side, as a fraction of the pad (docs/06 §3).
    public static let minimumSize = 0.05

    /// A new zone dragged from `start` to `end`.
    public static func created(from start: NormPoint, to end: NormPoint, snapping: ZoneSnapping) -> NormRect {
        let start = start.clamped
        let end = end.clamped
        var minX = snapping.snapX(min(start.x, end.x))
        var maxX = snapping.snapX(max(start.x, end.x))
        var minY = snapping.snapY(min(start.y, end.y))
        var maxY = snapping.snapY(max(start.y, end.y))
        // Too small: grow away from the start point.
        if maxX - minX < minimumSize {
            if end.x >= start.x { maxX = minX + minimumSize } else { minX = maxX - minimumSize }
        }
        if maxY - minY < minimumSize {
            if end.y >= start.y { maxY = minY + minimumSize } else { minY = maxY - minimumSize }
        }
        return clamped(NormRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    /// `rect` moved by `dx`, `dy`, snapped as a whole and kept inside the pad.
    public static func moved(_ rect: NormRect, dx: Double, dy: Double, snapping: ZoneSnapping) -> NormRect {
        var moved = rect
        moved.x += dx
        moved.y += dy
        moved.x += snapping.shift([moved.x, moved.maxX], targets: snapping.xTargets)
        moved.y += snapping.shift([moved.y, moved.maxY], targets: snapping.yTargets)
        return clamped(moved)
    }

    /// `rect` with `handle` dragged to `point`. The opposite edges stay put.
    public static func resized(
        _ rect: NormRect, handle: ZoneHandle, to point: NormPoint, snapping: ZoneSnapping
    ) -> NormRect {
        let point = point.clamped
        var minX = rect.x
        var maxX = rect.maxX
        var minY = rect.y
        var maxY = rect.maxY
        if handle.movesMinX { minX = max(0, min(snapping.snapX(point.x), maxX - minimumSize)) }
        if handle.movesMaxX { maxX = min(1, max(snapping.snapX(point.x), minX + minimumSize)) }
        if handle.movesMinY { minY = max(0, min(snapping.snapY(point.y), maxY - minimumSize)) }
        if handle.movesMaxY { maxY = min(1, max(snapping.snapY(point.y), minY + minimumSize)) }
        return clamped(NormRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    /// `rect` nudged by `dx`, `dy` (arrow keys: 1%, or 5% with Shift), kept inside the pad.
    public static func nudged(_ rect: NormRect, dx: Double, dy: Double) -> NormRect {
        var moved = rect
        moved.x += dx
        moved.y += dy
        return clamped(moved)
    }

    /// The arrow-key step: 1%, or 5% with Shift.
    public static func nudgeStep(shift: Bool) -> Double {
        shift ? 0.05 : 0.01
    }

    /// `rect` made valid: each side between ``minimumSize`` and 1, moved inside the pad, and
    /// rounded to 0.01% so repeated edits don't collect floating-point noise.
    public static func clamped(_ rect: NormRect) -> NormRect {
        let width = min(max(rect.width, minimumSize), 1)
        let height = min(max(rect.height, minimumSize), 1)
        let x = min(max(rect.x, 0), 1 - width)
        let y = min(max(rect.y, 0), 1 - height)
        return NormRect(x: tidy(x), y: tidy(y), width: tidy(width), height: tidy(height))
    }

    /// `value` rounded to 4 decimals.
    public static func tidy(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }
}
