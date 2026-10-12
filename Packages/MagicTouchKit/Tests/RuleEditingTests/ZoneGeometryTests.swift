import ConfigModel
import CoreGraphics
import Foundation
import Testing

@testable import RuleEditing

private func approx(_ lhs: Double, _ rhs: Double, _ tolerance: Double = 1e-9) -> Bool {
    abs(lhs - rhs) <= tolerance
}

private func approx(_ lhs: NormRect, _ rhs: NormRect) -> Bool {
    approx(lhs.x, rhs.x, 1e-6) && approx(lhs.y, rhs.y, 1e-6) && approx(lhs.width, rhs.width, 1e-6)
        && approx(lhs.height, rhs.height, 1e-6)
}

@Suite struct CanvasMappingTests {
    let mapping = CanvasMapping(size: CGSize(width: 400, height: 250))

    @Test func theOriginIsBottomLeftOnThePadAndTopLeftInTheView() {
        #expect(mapping.viewPoint(NormPoint(x: 0, y: 0)) == CGPoint(x: 0, y: 250))
        #expect(mapping.viewPoint(NormPoint(x: 1, y: 1)) == CGPoint(x: 400, y: 0))
        let point = mapping.viewPoint(NormPoint(x: 0.25, y: 0.8))
        #expect(approx(point.x, 100) && approx(point.y, 50, 1e-9))
        let back = mapping.normPoint(CGPoint(x: 100, y: 50))
        #expect(approx(back.x, 0.25) && approx(back.y, 0.8))
    }

    @Test func zoneRectsFlipAndRoundTrip() {
        // Top Edge: y 0.8…1 is the top strip of the view.
        let top = mapping.viewRect(NormRect(x: 0, y: 0.8, width: 1, height: 0.2))
        #expect(approx(top.minX, 0) && approx(top.minY, 0) && approx(top.width, 400) && approx(top.height, 50))
        // Right Edge: the right 20%, full height.
        let right = mapping.viewRect(ZonePreset.rightEdge.rect)
        #expect(approx(right.minX, 320) && approx(right.minY, 0) && approx(right.height, 250))
        for preset in ZonePreset.allCases {
            #expect(approx(mapping.normRect(mapping.viewRect(preset.rect)), preset.rect), "\(preset)")
        }
        // Drag offsets: down in the view is down on the pad.
        let offset = mapping.normOffset(CGSize(width: 40, height: 25))
        #expect(approx(offset.dx, 0.1) && approx(offset.dy, -0.1))
    }

    @Test func pointsOutsideThePadMapOutsideAndClamp() {
        let outside = mapping.normPoint(CGPoint(x: -40, y: 300))
        #expect(outside.x < 0 && outside.y < 0)
        #expect(outside.clamped == NormPoint(x: 0, y: 0))
        #expect(CanvasMapping(size: .zero).normPoint(CGPoint(x: 5, y: 5)) == NormPoint(x: 0, y: 0))
    }

    @Test func theAspectRatioComesFromTheDeviceOrIs16By10() {
        #expect(approx(PadShape.aspectRatio(surfaceSizeMM: SIMD2(160, 100)), 1.6, 1e-6))
        #expect(approx(PadShape.aspectRatio(surfaceSizeMM: SIMD2(160, 115)), 160.0 / 115.0, 1e-6))
        #expect(PadShape.aspectRatio(surfaceSizeMM: nil) == 1.6)
        #expect(PadShape.aspectRatio(surfaceSizeMM: SIMD2(0, 100)) == 1.6)
        #expect(PadShape.aspectRatio(surfaceSizeMM: SIMD2(1000, 1)) == 1.6)
        #expect(PadShape.cornerRadius(width: 500) == 20)
        #expect(PadShape.gridLines.count == 9)
    }
}

@Suite struct ZoneHitTestingTests {
    let mapping = CanvasMapping(size: CGSize(width: 500, height: 300))
    let edge = Zone(name: "Right Edge", rect: ZonePreset.rightEdge.rect, color: "#FF9F0A")
    let knob = Zone(name: "Knob", rect: NormRect(x: 0.85, y: 0.4, width: 0.1, height: 0.2), color: "#FF0000")
    let half = Zone(name: "Left Half", rect: ZonePreset.leftHalf.rect, color: "#32ADE6")

    @Test func smallerZonesAreDrawnAboveLargerOnesAndTheSelectionOnTop() {
        #expect(
            ZoneHitTesting.drawOrder([knob, edge, half], selected: nil).map(\.name) == [
                "Left Half", "Right Edge", "Knob",
            ])
        #expect(ZoneHitTesting.drawOrder([knob, edge, half], selected: half.id).last?.name == "Left Half")
    }

    @Test func labelsMoveToTheBottomWhenAZoneAboveCoversTheirCorner() {
        let top = Zone(name: "Top Edge", rect: ZonePreset.topEdge.rect, color: "#64D2FF")
        let left = Zone(name: "Left Edge", rect: ZonePreset.leftEdge.rect, color: "#30D158")
        let order = ZoneHitTesting.drawOrder([edge, left, top, knob], selected: nil)
        #expect(ZoneHitTesting.labelsAtBottom(order) == [edge.id, left.id])
        #expect(ZoneHitTesting.labelsAtBottom(ZoneHitTesting.drawOrder([knob, half], selected: nil)).isEmpty)
    }

    @Test func theTopmostZoneUnderThePointerIsHit() {
        let inKnob = mapping.viewPoint(NormPoint(x: 0.9, y: 0.5))
        #expect(ZoneHitTesting.hit(at: inKnob, zones: [edge, knob], selected: nil, mapping: mapping) == .zone(knob.id))
        let inEdge = mapping.viewPoint(NormPoint(x: 0.9, y: 0.1))
        #expect(ZoneHitTesting.hit(at: inEdge, zones: [edge, knob], selected: nil, mapping: mapping) == .zone(edge.id))
        let empty = mapping.viewPoint(NormPoint(x: 0.6, y: 0.5))
        #expect(ZoneHitTesting.hit(at: empty, zones: [edge, knob], selected: nil, mapping: mapping) == .empty)
    }

    @Test func theSelectedZonesHandlesComeFirst() {
        for handle in ZoneHandle.allCases {
            let point = mapping.viewPoint(handle.point(on: edge.rect))
            let nudged = CGPoint(x: point.x + 3, y: point.y - 3)
            #expect(
                ZoneHitTesting.hit(at: nudged, zones: [edge, knob], selected: edge.id, mapping: mapping)
                    == .handle(edge.id, handle), "\(handle)")
        }
        // Not selected: no handles, just the zone.
        let corner = mapping.viewPoint(ZoneHandle.topLeft.point(on: edge.rect))
        let inside = CGPoint(x: corner.x + 3, y: corner.y + 3)
        #expect(ZoneHitTesting.hit(at: inside, zones: [edge], selected: nil, mapping: mapping) == .zone(edge.id))
        // The selected zone wins over a smaller zone inside it.
        let inKnob = mapping.viewPoint(NormPoint(x: 0.9, y: 0.5))
        #expect(
            ZoneHitTesting.hit(at: inKnob, zones: [edge, knob], selected: edge.id, mapping: mapping) == .zone(edge.id))
    }

    @Test func handlesSitOnTheCornersAndEdgeMiddles() {
        let rect = NormRect(x: 0.2, y: 0.1, width: 0.4, height: 0.6)
        #expect(ZoneHandle.topLeft.point(on: rect) == NormPoint(x: 0.2, y: rect.maxY))
        #expect(ZoneHandle.bottom.point(on: rect) == NormPoint(x: 0.4, y: 0.1))
        #expect(ZoneHandle.right.point(on: rect).x == rect.maxX)
        #expect(ZoneHandle.allCases.filter(\.movesMaxY) == [.topLeft, .top, .topRight])
    }
}

@Suite struct ZoneDragMathTests {
    let snap = ZoneSnapping(enabled: true)

    @Test func creatingADragSnapsToTheGridInEitherDirection() {
        let rect = ZoneDragMath.created(
            from: NormPoint(x: 0.62, y: 0.71), to: NormPoint(x: 0.28, y: 0.19), snapping: snap)
        #expect(approx(rect, NormRect(x: 0.3, y: 0.2, width: 0.3, height: 0.5)))
        let free = ZoneDragMath.created(
            from: NormPoint(x: 0.12, y: 0.13), to: NormPoint(x: 0.42, y: 0.33), snapping: .off)
        #expect(approx(free, NormRect(x: 0.12, y: 0.13, width: 0.3, height: 0.2)))
    }

    @Test func aTinyOrOutsideDragMakesAValidZone() {
        let tiny = ZoneDragMath.created(
            from: NormPoint(x: 0.5, y: 0.5), to: NormPoint(x: 0.51, y: 0.49), snapping: .off)
        #expect(approx(tiny.width, 0.05) && approx(tiny.height, 0.05))
        #expect(approx(tiny.x, 0.5) && approx(tiny.maxY, 0.5))
        let outside = ZoneDragMath.created(
            from: NormPoint(x: 0.9, y: 0.9), to: NormPoint(x: 1.4, y: 1.3), snapping: .off)
        #expect(approx(outside, NormRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1)))
        let corner = ZoneDragMath.created(from: NormPoint(x: 0.99, y: 0.99), to: NormPoint(x: 1, y: 1), snapping: .off)
        #expect(approx(corner, NormRect(x: 0.95, y: 0.95, width: 0.05, height: 0.05)))
    }

    @Test func movingKeepsTheSizeAndStaysOnThePad() {
        let rect = NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        #expect(
            approx(
                ZoneDragMath.moved(rect, dx: 0.13, dy: -0.07, snapping: .off),
                NormRect(x: 0.53, y: 0.33, width: 0.2, height: 0.2)))
        #expect(
            approx(
                ZoneDragMath.moved(rect, dx: 0.13, dy: -0.07, snapping: snap),
                NormRect(x: 0.55, y: 0.35, width: 0.2, height: 0.2)))
        #expect(
            approx(
                ZoneDragMath.moved(rect, dx: 0.9, dy: -0.9, snapping: .off),
                NormRect(x: 0.8, y: 0, width: 0.2, height: 0.2)))
    }

    @Test func movingSnapsToOtherZonesEdges() {
        // Another zone's left edge at 0.723: a zone whose right edge comes within 1.5% snaps to it.
        let snapping = ZoneSnapping(enabled: true, others: [NormRect(x: 0.723, y: 0, width: 0.2, height: 1)])
        let rect = NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let moved = ZoneDragMath.moved(rect, dx: 0.115, dy: 0, snapping: snapping)
        #expect(approx(moved.maxX, 0.723, 1e-4))
        #expect(approx(moved.width, 0.2))
        // Far from any edge: the grid.
        let gridded = ZoneDragMath.moved(rect, dx: 0.04, dy: 0, snapping: snapping)
        #expect(approx(gridded.x, 0.45))
    }

    @Test func resizingMovesOnlyTheHandlesEdges() {
        let rect = NormRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let right = ZoneDragMath.resized(rect, handle: .right, to: NormPoint(x: 0.77, y: 0.95), snapping: .off)
        #expect(approx(right, NormRect(x: 0.2, y: 0.2, width: 0.57, height: 0.4)))
        let topLeft = ZoneDragMath.resized(rect, handle: .topLeft, to: NormPoint(x: 0.11, y: 0.88), snapping: snap)
        #expect(approx(topLeft, NormRect(x: 0.1, y: 0.2, width: 0.5, height: 0.7)))
        let bottom = ZoneDragMath.resized(rect, handle: .bottom, to: NormPoint(x: 0, y: -0.5), snapping: .off)
        #expect(approx(bottom, NormRect(x: 0.2, y: 0, width: 0.4, height: 0.6)))
    }

    @Test func resizingKeepsTheMinimumSizeAndDoesNotFlip() {
        let rect = NormRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let crushed = ZoneDragMath.resized(rect, handle: .left, to: NormPoint(x: 0.9, y: 0.5), snapping: .off)
        #expect(approx(crushed, NormRect(x: 0.55, y: 0.2, width: 0.05, height: 0.4)))
        let flat = ZoneDragMath.resized(rect, handle: .top, to: NormPoint(x: 0.5, y: 0.0), snapping: snap)
        #expect(approx(flat, NormRect(x: 0.2, y: 0.2, width: 0.4, height: 0.05)))
        let edge = NormRect(x: 0.95, y: 0, width: 0.05, height: 1)
        let squeezed = ZoneDragMath.resized(edge, handle: .left, to: NormPoint(x: 1.2, y: 0.5), snapping: .off)
        #expect(approx(squeezed, edge))
    }

    @Test func arrowKeysNudgeByOneOrFivePercentWithinThePad() {
        #expect(ZoneDragMath.nudgeStep(shift: false) == 0.01)
        #expect(ZoneDragMath.nudgeStep(shift: true) == 0.05)
        let rect = NormRect(x: 0.8, y: 0, width: 0.2, height: 1)
        #expect(approx(ZoneDragMath.nudged(rect, dx: -0.01, dy: 0), NormRect(x: 0.79, y: 0, width: 0.2, height: 1)))
        #expect(approx(ZoneDragMath.nudged(rect, dx: 0.05, dy: 0.05), rect))
        var walked = NormRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3)
        for _ in 0..<7 { walked = ZoneDragMath.nudged(walked, dx: 0.01, dy: 0) }
        #expect(walked.x == 0.17)  // no floating-point noise
    }

    @Test func clampingFixesAnyRect() {
        #expect(
            ZoneDragMath.clamped(NormRect(x: -0.2, y: 0.9, width: 0.01, height: 2))
                == NormRect(x: 0, y: 0, width: 0.05, height: 1))
        #expect(ZoneDragMath.clamped(NormRect(x: 0.35000000000000003, y: 0, width: 0.3, height: 0.3)).x == 0.35)
    }

    @Test func snappingPrefersNearbyEdgesThenTheGrid() {
        let snapping = ZoneSnapping(enabled: true, others: [NormRect(x: 0.333, y: 0.1, width: 0.2, height: 0.2)])
        #expect(approx(snapping.snapX(0.34), 0.333))
        #expect(approx(snapping.snapX(0.41), 0.4))
        #expect(approx(snapping.snapY(0.99), 1))
        #expect(approx(snapping.snapY(0.31), 0.3))
        #expect(ZoneSnapping.off.snapX(0.123) == 0.123)
    }
}
