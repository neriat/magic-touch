import ConfigModel
import RuleEditing
import SwiftUI

/// The big zone canvas of the Zones screen (docs/07 §4): drag on the empty pad to draw a zone,
/// drag a zone to move it, drag one of its 8 handles to resize it; arrow keys nudge the
/// selected zone by 1% (⇧ 5%), ⌫ deletes it, Esc deselects. The math lives in
/// ``ZoneDragMath``; each finished drag is one saved, undoable edit.
struct ZoneCanvasEditor: View {
    @Environment(EditorContext.self) private var context
    /// Called to delete the selected zone (with confirmation when rules use it).
    var onDelete: (Zone) -> Void = { _ in }

    @State private var drag: ZoneDragState?
    @FocusState private var focused: Bool

    var body: some View {
        TrackpadCanvas(
            zones: displayedZones, selectedZoneID: context.selectedZoneID, showsGrid: context.showsZoneGrid,
            aspectRatio: context.padAspectRatio, onSelect: { context.selectedZoneID = $0 },
            overlay: { mapping in
                ZStack(alignment: .topLeading) {
                    Color.clear.accessibilityHidden(true)
                    if case .create = drag?.kind, let rect = drag?.rect { draft(rect, mapping: mapping) }
                    if let zone = selectedZone { handles(for: zone, mapping: mapping) }
                }
                .contentShape(Rectangle())
                .gesture(dragGesture(mapping))
            }
        )
        .focusable()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
            nudge(press) ? .handled : .ignored
        }
        .onDeleteCommand { if let zone = selectedZone { onDelete(zone) } }
        .onExitCommand { context.selectedZoneID = nil }
        .accessibilityIdentifier("zoneCanvas")
        .accessibilityHint(
            Text("Drag on the pad to draw a zone. Arrow keys move the selected zone; Shift moves it 5%."))
    }

    // MARK: Zones

    private var selectedZone: Zone? {
        displayedZones.first { $0.id == context.selectedZoneID }
    }

    /// The zones with the one being dragged at its new place.
    private var displayedZones: [Zone] {
        var zones = context.zones
        guard let drag, let rect = drag.rect else { return zones }
        switch drag.kind {
        case .move(let id, _), .resize(let id, _, _):
            if let index = zones.firstIndex(where: { $0.id == id }) { zones[index].rect = rect }
        case .create:
            break
        }
        return zones
    }

    private func snapping(excluding id: UUID?) -> ZoneSnapping {
        ZoneSnapping(enabled: context.snapsZones, others: context.zones.filter { $0.id != id }.map(\.rect))
    }

    // MARK: Dragging

    private func dragGesture(_ mapping: CanvasMapping) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                focused = true
                if drag == nil { begin(at: value.startLocation, mapping: mapping) }
                guard var state = drag else { return }
                let moved = hypot(value.translation.width, value.translation.height) >= 3
                guard moved else { return }
                state.rect = rect(for: state.kind, value: value, mapping: mapping)
                drag = state
            }
            .onEnded { _ in
                finish()
            }
    }

    private func begin(at point: CGPoint, mapping: CanvasMapping) {
        let zones = context.zones
        switch ZoneHitTesting.hit(at: point, zones: zones, selected: context.selectedZoneID, mapping: mapping) {
        case .handle(let id, let handle):
            guard let zone = zones.first(where: { $0.id == id }) else { return }
            drag = ZoneDragState(kind: .resize(id, handle, from: zone.rect))
        case .zone(let id):
            guard let zone = zones.first(where: { $0.id == id }) else { return }
            context.selectedZoneID = id
            drag = ZoneDragState(kind: .move(id, from: zone.rect))
        case .empty:
            drag = ZoneDragState(kind: .create(start: mapping.normPoint(point)))
        }
    }

    private func rect(for kind: ZoneDragState.Kind, value: DragGesture.Value, mapping: CanvasMapping) -> NormRect {
        switch kind {
        case .create(let start):
            return ZoneDragMath.created(
                from: start, to: mapping.normPoint(value.location), snapping: snapping(excluding: nil))
        case .move(let id, let from):
            let offset = mapping.normOffset(value.translation)
            return ZoneDragMath.moved(from, dx: offset.dx, dy: offset.dy, snapping: snapping(excluding: id))
        case .resize(let id, let handle, let from):
            return ZoneDragMath.resized(
                from, handle: handle, to: mapping.normPoint(value.location), snapping: snapping(excluding: id))
        }
    }

    private func finish() {
        defer { drag = nil }
        guard let drag else { return }
        guard let rect = drag.rect else {
            // A click: on the empty pad it clears the selection.
            if case .create = drag.kind { context.selectedZoneID = nil }
            return
        }
        switch drag.kind {
        case .create:
            if let zone = context.model.createZone(rect: rect) { context.selectedZoneID = zone.id }
        case .move(let id, let from), .resize(let id, _, let from):
            guard rect != from else { return }
            context.model.updateZone(id, ZoneChange(rect: rect), actionName: "Move Zone")
        }
    }

    // MARK: Keyboard

    private func nudge(_ press: KeyPress) -> Bool {
        guard let zone = selectedZone else { return false }
        let step = ZoneDragMath.nudgeStep(shift: press.modifiers.contains(.shift))
        let (dx, dy): (Double, Double) =
            switch press.key {
            case .leftArrow: (-step, 0)
            case .rightArrow: (step, 0)
            case .upArrow: (0, step)
            case .downArrow: (0, -step)
            default: (0, 0)
            }
        let rect = ZoneDragMath.nudged(zone.rect, dx: dx, dy: dy)
        if rect != zone.rect { context.model.updateZone(zone.id, ZoneChange(rect: rect), actionName: "Move Zone") }
        return true
    }

    // MARK: Drawing

    private func draft(_ rect: NormRect, mapping: CanvasMapping) -> some View {
        let frame = mapping.viewRect(rect)
        return Rectangle()
            .fill(Color.accentColor.opacity(0.15))
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func handles(for zone: Zone, mapping: CanvasMapping) -> some View {
        ForEach(ZoneHandle.allCases, id: \.self) { handle in
            let point = mapping.viewPoint(handle.point(on: zone.rect))
            RoundedRectangle(cornerRadius: 2)
                .fill(.white)
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                .frame(width: 9, height: 9)
                .position(point)
                .pointerStyle(.frameResize(position: handle.resizePosition))
                .accessibilityHidden(true)
        }
    }
}

/// A drag in progress on the zone canvas.
struct ZoneDragState: Equatable {
    /// What the drag does.
    enum Kind: Equatable {
        case create(start: NormPoint)
        case move(UUID, from: NormRect)
        case resize(UUID, ZoneHandle, from: NormRect)
    }

    var kind: Kind
    /// The rectangle as it would be saved now (`nil` until the pointer moved).
    var rect: NormRect?
}

extension ZoneHandle {
    /// The resize cursor of the handle.
    fileprivate var resizePosition: FrameResizePosition {
        switch self {
        case .topLeft: .topLeading
        case .top: .top
        case .topRight: .topTrailing
        case .right: .trailing
        case .bottomRight: .bottomTrailing
        case .bottom: .bottom
        case .bottomLeft: .bottomLeading
        case .left: .leading
        }
    }
}

#Preview("Zone canvas") {
    let context = PreviewData.context()
    context.selectedZoneID = context.zones.first?.id
    return ZoneCanvasEditor()
        .environment(context)
        .padding()
        .frame(width: 560)
}
