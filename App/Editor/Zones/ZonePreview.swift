import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The rule editor's small canvas (docs/07 §3.2 item 2): the rule's zone highlighted and the
/// others faded. Option-drag on it draws a new zone for the rule.
struct ZonePreview: View {
    let zones: [Zone]
    /// The rule's zone, or `nil` for the whole pad.
    let selectedZoneID: UUID?
    var aspectRatio: Double = PadShape.defaultAspectRatio
    /// Called with the rectangle of a zone drawn with option-drag.
    let onDraw: (NormRect) -> Void

    @State private var start: NormPoint?
    @State private var draft: NormRect?

    var body: some View {
        TrackpadCanvas(
            zones: zones, selectedZoneID: selectedZoneID, dimsUnselected: true, showsGrid: false,
            aspectRatio: aspectRatio, onSelect: nil,
            overlay: { mapping in
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if selectedZoneID == nil {
                        Text("Whole Pad")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if let draft {
                        let frame = mapping.viewRect(draft)
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.2))
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
                .contentShape(Rectangle())
                .gesture(drawGesture(mapping))
            }
        )
        .frame(maxWidth: 360, maxHeight: 180)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("zonePreview")
        .help("Option-drag to draw a new zone for this rule")
    }

    private func drawGesture(_ mapping: CanvasMapping) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { value in
                if start == nil {
                    guard NSEvent.modifierFlags.contains(.option) else { return }
                    start = mapping.normPoint(value.startLocation)
                }
                guard let start else { return }
                draft = ZoneDragMath.created(
                    from: start, to: mapping.normPoint(value.location),
                    snapping: ZoneSnapping(enabled: true, others: zones.map(\.rect)))
            }
            .onEnded { _ in
                if let draft { onDraw(draft) }
                start = nil
                draft = nil
            }
    }
}

#Preview("Zone preview") {
    let zones = [Zone.preset(.rightEdge), Zone.preset(.leftEdge), Zone.preset(.topEdge)]
    return VStack {
        ZonePreview(zones: zones, selectedZoneID: zones[0].id) { _ in }
        ZonePreview(zones: zones, selectedZoneID: nil) { _ in }
    }
    .padding()
    .frame(width: 400)
}
