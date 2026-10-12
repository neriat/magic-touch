import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The trackpad canvas (docs/07 §2): a rounded pad with the device's aspect ratio, a faint 10%
/// grid, and the zones as translucent fills with a stroke and a label. Static — it never shows
/// live touches. Interactive editors draw on top through `overlay`, in the pad's coordinates.
struct TrackpadCanvas<Overlay: View>: View {
    /// The zones to draw.
    let zones: [Zone]
    /// The highlighted zone.
    var selectedZoneID: UUID?
    /// Draws the zones other than the selected one faded (the rule editor's preview).
    var dimsUnselected = false
    /// Shows the 10% grid.
    var showsGrid = true
    /// Shows the zone names.
    var showsLabels = true
    /// Width ÷ height of the pad.
    var aspectRatio: Double = PadShape.defaultAspectRatio
    /// Called when VoiceOver activates a zone.
    var onSelect: ((UUID) -> Void)?
    /// Drawn above the zones, sized to the pad.
    @ViewBuilder var overlay: (CanvasMapping) -> Overlay

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { proxy in
            let mapping = CanvasMapping(size: proxy.size)
            let shape = RoundedRectangle(cornerRadius: PadShape.cornerRadius(width: proxy.size.width))
            ZStack(alignment: .topLeading) {
                shape
                    .fill(
                        Color(nsColor: .controlBackgroundColor).shadow(.inner(color: .black.opacity(0.18), radius: 4)))
                if showsGrid { grid(mapping).accessibilityHidden(true) }
                let ordered = ZoneHitTesting.drawOrder(zones, selected: selectedZoneID)
                let labelsAtBottom = ZoneHitTesting.labelsAtBottom(ordered)
                ForEach(ordered) { zone in
                    zoneView(zone, mapping: mapping, labelAtBottom: labelsAtBottom.contains(zone.id))
                }
                overlay(mapping)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Trackpad"))
    }

    private func grid(_ mapping: CanvasMapping) -> some View {
        Path { path in
            for line in PadShape.gridLines {
                let x = mapping.viewPoint(NormPoint(x: line, y: 0)).x
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: mapping.size.height))
                let y = mapping.viewPoint(NormPoint(x: 0, y: line)).y
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: mapping.size.width, y: y))
            }
        }
        .stroke(Color.secondary.opacity(0.15), lineWidth: 0.5)
    }

    private func zoneView(_ zone: Zone, mapping: CanvasMapping, labelAtBottom: Bool) -> some View {
        let frame = mapping.viewRect(zone.rect)
        let selected = zone.id == selectedZoneID
        let dimmed = dimsUnselected && !selected
        let color = Color(hex: zone.color)
        let highContrast = contrast == .increased
        return ZStack(alignment: labelAtBottom ? .bottomLeading : .topLeading) {
            Rectangle()
                .fill(color.opacity(highContrast ? 0.3 : (selected ? 0.35 : 0.18)))
            Rectangle()
                .strokeBorder(color, lineWidth: (selected ? 2.5 : 1.5) + (highContrast ? 1 : 0))
            if showsLabels, frame.width > 36, frame.height > 16 {
                Text(zone.name)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .opacity(dimmed ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(zone.name))
        .accessibilityValue(Text(ZoneText.frame(zone.rect)))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityAddTraits(onSelect == nil ? [] : [.isButton])
        .accessibilityAction { onSelect?(zone.id) }
        .accessibilityIdentifier("zone-\(zone.name)")
    }
}

extension TrackpadCanvas where Overlay == EmptyView {
    /// A canvas without an overlay.
    init(
        zones: [Zone], selectedZoneID: UUID? = nil, dimsUnselected: Bool = false, showsGrid: Bool = true,
        showsLabels: Bool = true, aspectRatio: Double = PadShape.defaultAspectRatio
    ) {
        self.init(
            zones: zones, selectedZoneID: selectedZoneID, dimsUnselected: dimsUnselected, showsGrid: showsGrid,
            showsLabels: showsLabels, aspectRatio: aspectRatio, onSelect: nil, overlay: { _ in EmptyView() })
    }
}

/// Zone geometry as text, for labels and VoiceOver.
enum ZoneText {
    /// A fraction as a whole or one-decimal percentage, such as "80%".
    static func percent(_ value: Double) -> String {
        (value).formatted(.percent.precision(.fractionLength(0...1)))
    }

    /// "x 80%, y 0%, 20% × 100%".
    static func frame(_ rect: NormRect) -> String {
        String(
            localized:
                "x \(percent(rect.x)), y \(percent(rect.y)), \(percent(rect.width)) × \(percent(rect.height))")
    }
}

extension Color {
    /// The color of a `#RRGGBB` string, gray when it isn't one.
    init(hex: HexColor) {
        if let rgb = hex.components {
            self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
        } else {
            self = .gray
        }
    }
}

#Preview("Trackpad canvas") {
    TrackpadCanvas(
        zones: [
            Zone.preset(.rightEdge), Zone.preset(.leftEdge), Zone.preset(.topEdge),
            Zone(name: "Knob", rect: NormRect(x: 0.4, y: 0.35, width: 0.2, height: 0.3), color: "#BF5AF2"),
        ])
        .padding()
        .frame(width: 520)
}

#Preview("Selected, others dimmed, no grid") {
    let zones = [Zone.preset(.rightEdge), Zone.preset(.leftEdge), Zone.preset(.center)]
    return TrackpadCanvas(
        zones: zones, selectedZoneID: zones[0].id, dimsUnselected: true, showsGrid: false,
        aspectRatio: 160.0 / 115.0
    )
    .padding()
    .frame(width: 320)
}
