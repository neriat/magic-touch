import ConfigModel
import RuleEditing
import SwiftUI

/// The zone list of the Zones screen (docs/07 §4): presets and custom zones, "+ Add" and
/// "Presets ▾".
struct ZonesListView: View {
    @Environment(EditorContext.self) private var context
    @State private var deleting: Zone?

    var body: some View {
        @Bindable var context = context
        List(selection: $context.selectedZoneID) {
            ForEach(context.zones) { zone in
                ZoneRow(zone: zone, uses: uses(zone))
                    .tag(zone.id)
                    .contextMenu {
                        Button("Delete…", role: .destructive) { deleting = zone }
                    }
            }
        }
        .overlay {
            if context.zones.isEmpty {
                ContentUnavailableView(
                    "No Zones", systemImage: "rectangle.dashed",
                    description: Text("Add a zone, pick a preset, or drag on the trackpad to draw one."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    context.addZone()
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add a zone (⇧⌘N)")
                .accessibilityIdentifier("addZone")
                PresetMenu()
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
            .disabled(context.snapshot == nil)
        }
        .onDeleteCommand {
            if let zone = context.zones.first(where: { $0.id == context.selectedZoneID }) { deleting = zone }
        }
        .sheet(item: $deleting) { zone in
            DeleteZoneSheet(zone: zone) { deleting = nil }
        }
        .navigationTitle("Zones")
    }

    private func uses(_ zone: Zone) -> Int {
        guard let snapshot = context.snapshot else { return 0 }
        return ZoneEdits.rules(using: zone.id, in: snapshot).count
    }
}

/// One zone in the list: its color, name, and whether it is a preset.
private struct ZoneRow: View {
    let zone: Zone
    let uses: Int

    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(hex: zone.color))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(zone.name)
            Spacer()
            if zone.builtInPreset != nil {
                Text("preset")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .badge(uses)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("zoneRow-\(zone.name)")
    }
}

/// "Presets ▾": the presets not in the list yet.
private struct PresetMenu: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let present = Set(
            context.zones.compactMap { zone in
                context.snapshot.map { ZoneEdits.isDeclared(zone.id, in: $0) } == true ? zone.builtInPreset : nil
            })
        Menu("Presets") {
            ForEach(ZonePreset.allCases, id: \.self) { preset in
                Button(preset.defaultName) {
                    if let zone = context.model.addPreset(preset) { context.selectedZoneID = zone.id }
                }
                .disabled(present.contains(preset))
            }
        }
        .fixedSize()
        .help("Add a preset zone")
        .accessibilityIdentifier("zonePresets")
    }
}

/// The detail column of the Zones screen: the big canvas and the selected zone's inspector.
struct ZoneDetailView: View {
    @Environment(EditorContext.self) private var context
    @State private var deleting: Zone?

    var body: some View {
        @Bindable var context = context
        Form {
            Section {
                ZoneCanvasEditor { deleting = $0 }
                    .padding(.vertical, 4)
                HStack {
                    Toggle("Grid", isOn: $context.showsZoneGrid)
                    Toggle("Snap", isOn: $context.snapsZones)
                        .help("Snap to a 5% grid and to the edges of other zones")
                    Spacer()
                    Text("Drag on the pad to draw a zone.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
            if let zone = context.zones.first(where: { $0.id == context.selectedZoneID }) {
                ZoneInspector(zone: zone) { deleting = zone }
                    .id(zone.id)
            } else {
                Section {
                    Text("Select a zone to edit it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $deleting) { zone in
            DeleteZoneSheet(zone: zone) { deleting = nil }
        }
        .navigationTitle(context.zones.first { $0.id == context.selectedZoneID }?.name ?? String(localized: "Zones"))
    }
}

/// Name, color, rectangle, the rules that use the zone, Reset preset and Delete.
struct ZoneInspector: View {
    @Environment(EditorContext.self) private var context
    let zone: Zone
    let delete: () -> Void

    var body: some View {
        Section("Zone") {
            CommitTextField("Name", text: name, identifier: "zoneName")
            LabeledContent("Color") {
                ColorSwatches(selection: zone.color) { color in
                    context.model.updateZone(zone.id, ZoneChange(color: color), actionName: "Change Zone Color")
                }
            }
        }
        Section {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    PercentField(title: "X", value: zone.rect.x, identifier: "zoneX") { set(\.x, $0) }
                    PercentField(title: "Y", value: zone.rect.y, identifier: "zoneY") { set(\.y, $0) }
                }
                GridRow {
                    PercentField(title: "Width", value: zone.rect.width, identifier: "zoneWidth") { set(\.width, $0) }
                    PercentField(title: "Height", value: zone.rect.height, identifier: "zoneHeight") {
                        set(\.height, $0)
                    }
                }
            }
        } header: {
            Text("Position and Size")
        } footer: {
            Text("Percent of the trackpad, from its bottom-left corner. At least 5% × 5%.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Section {
            let users = users
            Button {
                context.showRules(users.compactMap(\.ruleID))
            } label: {
                Label(usedByText(users.count), systemImage: "arrow.right.circle")
            }
            .buttonStyle(.borderless)
            .disabled(users.isEmpty)
            .accessibilityIdentifier("zoneUsedBy")
            HStack {
                if zone.builtInPreset != nil {
                    Button("Reset Preset") { context.model.resetPreset(zone.id) }
                        .disabled(zone.rect == zone.builtInPreset?.rect)
                        .help("Put the preset back to its default rectangle")
                }
                Spacer()
                Button("Delete Zone…", role: .destructive, action: delete)
                    .accessibilityIdentifier("deleteZone")
            }
        }
    }

    private var users: [RuleEntry] {
        guard let snapshot = context.snapshot else { return [] }
        return ZoneEdits.rules(using: zone.id, in: snapshot)
    }

    private func usedByText(_ count: Int) -> String {
        count == 0 ? String(localized: "Not used by any rule") : String(localized: "Used by \(count) rule(s)")
    }

    private var name: Binding<String> {
        Binding(
            get: { zone.name },
            set: { newName in
                guard newName != zone.name,
                    let renamed = context.model.updateZone(
                        zone.id, ZoneChange(name: newName), actionName: "Rename Zone")
                else { return }
                context.selectedZoneID = renamed.id
            })
    }

    private func set(_ keyPath: WritableKeyPath<NormRect, Double>, _ value: Double) {
        var rect = zone.rect
        rect[keyPath: keyPath] = value
        guard rect != zone.rect else { return }
        context.model.updateZone(zone.id, ZoneChange(rect: rect))
    }
}

/// A percentage field that saves when it is submitted or loses focus.
struct PercentField: View {
    let title: LocalizedStringKey
    /// The value as a fraction (0…1).
    let value: Double
    let identifier: String
    let commit: (Double) -> Void

    /// The value in percent, as shown (one decimal).
    private var percent: Double { (value * 1000).rounded() / 10 }

    var body: some View {
        TextField(
            title,
            value: Binding(get: { percent }, set: { if $0 != percent { commit($0 / 100) } }),
            format: .number.precision(.fractionLength(0...1))
        )
        .monospacedDigit()
        .frame(minWidth: 70)
        .accessibilityIdentifier(identifier)
    }
}

/// The zone colors as a row of swatches.
struct ColorSwatches: View {
    let selection: HexColor
    let choose: (HexColor) -> Void

    private var colors: [HexColor] {
        var colors = ZoneEdits.palette
        if !colors.contains(where: { $0.hex.uppercased() == selection.hex.uppercased() }) { colors.append(selection) }
        return colors
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(colors, id: \.self) { color in
                let selected = color.hex.uppercased() == selection.hex.uppercased()
                Button {
                    choose(color)
                } label: {
                    Circle()
                        .fill(Color(hex: color))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.primary, lineWidth: selected ? 2 : 0))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: color.hex))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Deleting a zone (docs/07 §4): lists the rules that use it and where they go.
struct DeleteZoneSheet: View {
    @Environment(EditorContext.self) private var context
    let zone: Zone
    let done: () -> Void
    @State private var target: UUID?

    var body: some View {
        let users = users
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete \"\(zone.name)\"?")
                .font(.headline)
            if users.isEmpty {
                Text("No rule uses this zone.")
                    .foregroundStyle(.secondary)
            } else {
                Text("These rules use it:")
                ForEach(users) { entry in
                    Label(entry.name, systemImage: "hand.point.up.left")
                }
                Picker("Move them to", selection: $target) {
                    Text("Whole Pad").tag(UUID?.none)
                    ForEach(context.zones.filter { $0.id != zone.id }) { other in
                        Text(other.name).tag(Optional(other.id))
                    }
                }
                .accessibilityIdentifier("reassignZone")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: done)
                    .keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) {
                    let reassign: ZoneReassignment = target.map { .zone($0) } ?? .wholePad
                    if context.model.deleteZone(zone.id, reassign: users.isEmpty ? .refuse : reassign) {
                        context.selectedZoneID = nil
                    }
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("confirmDeleteZone")
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private var users: [RuleEntry] {
        guard let snapshot = context.snapshot else { return [] }
        return ZoneEdits.rules(using: zone.id, in: snapshot)
    }
}

#Preview("Zones list") {
    let context = PreviewData.context()
    context.sidebar = .zones
    return ZonesListView()
        .environment(context)
        .frame(width: 320, height: 420)
}

#Preview("Zone detail") {
    let context = PreviewData.context()
    context.selectedZoneID = context.zones.first?.id
    return ZoneDetailView()
        .environment(context)
        .frame(width: 560, height: 760)
}

#Preview("Delete zone") {
    let context = PreviewData.context()
    return Group {
        if let zone = context.zones.first { DeleteZoneSheet(zone: zone) {} }
    }
    .environment(context)
}
