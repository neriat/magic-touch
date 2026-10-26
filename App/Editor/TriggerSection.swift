import ConfigModel
import RuleEditing
import SwiftUI

/// Fingers, zone, zone mode, and the gesture with its parameters (docs/07 §3.2 items 3–5).
struct TriggerSection: View {
    @Binding var trigger: Trigger
    let zones: [Zone]
    /// Width ÷ height of the trackpad, for the zone preview.
    var aspectRatio: Double = PadShape.defaultAspectRatio
    /// Called with a zone drawn on the preview (option-drag): create it and use it.
    var drawZone: (NormRect) -> Void = { _ in }
    /// Opens the Zones screen at the rule's zone.
    var editZones: () -> Void = {}

    var body: some View {
        Section("Trigger") {
            Picker("Fingers", selection: $trigger.fingers) {
                ForEach(1...5, id: \.self) { count in
                    Text("\(count)").tag(count)
                        .accessibilityLabel(Text("\(count) fingers"))
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("fingers")

            HStack {
                Picker("Zone", selection: zoneSelection) {
                    Text("Whole Pad").tag(ZoneChoice.wholePad)
                    Section("Presets") {
                        ForEach(ZonePreset.allCases, id: \.self) { preset in
                            // A renamed preset shows its name.
                            Text(zones.first { $0.builtInPreset == preset }?.name ?? preset.defaultName)
                                .tag(ZoneChoice.preset(preset))
                        }
                    }
                    let custom = zones.filter { $0.builtInPreset == nil }
                    if !custom.isEmpty {
                        Section("Custom") {
                            ForEach(custom) { zone in Text(zone.name).tag(ZoneChoice.custom(zone.id)) }
                        }
                    }
                }
                .accessibilityIdentifier("zone")
                Button("Edit Zones…", action: editZones)
                    .help("Draw and edit zones")
                    .accessibilityIdentifier("editZones")
            }
            VStack(spacing: 4) {
                ZonePreview(zones: zones, selectedZoneID: currentZone?.id, aspectRatio: aspectRatio, onDraw: drawZone)
                Text("Option-drag on the pad to draw a new zone for this rule.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if trigger.zoneID != nil {
                Picker("Zone mode", selection: $trigger.zoneMode) {
                    Text("Start in").tag(ZoneMode.start)
                    Text("Stay in").tag(ZoneMode.stay)
                    Text("Centroid").tag(ZoneMode.centroid)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .help(zoneModeHelp)
            }

            Picker("Gesture", selection: gestureKind) {
                ForEach(GestureKind.Family.allCases) { family in
                    Section(family.rawValue) {
                        ForEach(family.kinds) { kind in
                            Label(kind.title, symbol: RulePresentation.symbol(kind.gesture(from: .tap)))
                                .tag(Optional(kind))
                        }
                    }
                }
                if GestureKind(trigger.gesture) == nil {
                    Text("Unsupported (\(trigger.gesture.typeName))").tag(GestureKind?.none)
                }
            }
            .accessibilityIdentifier("gesture")
            GestureParameters(gesture: $trigger.gesture)
            if let minimum = GestureKind(trigger.gesture)?.minimumFingers, trigger.fingers < minimum {
                Label("This gesture needs at least \(minimum) fingers.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
        }
    }

    private var zoneModeHelp: String {
        switch trigger.zoneMode {
        case .start: "Every finger starts inside the zone; movement may leave it."
        case .stay: "Every finger stays inside the zone for the whole gesture."
        case .centroid: "The middle point of the fingers is inside the zone when they settle."
        }
    }

    private var currentZone: Zone? {
        ZoneLookup.zone(trigger.zoneID, in: zones)
    }

    /// The zone menu's value.
    enum ZoneChoice: Hashable {
        case wholePad
        case preset(ZonePreset)
        case custom(UUID)
    }

    private var zoneSelection: Binding<ZoneChoice> {
        Binding(
            get: {
                guard let zone = currentZone else { return .wholePad }
                if let preset = zone.builtInPreset { return .preset(preset) }
                return .custom(zone.id)
            },
            set: { choice in
                switch choice {
                case .wholePad: trigger.zoneID = nil
                case .preset(let preset):
                    // A preset that is not declared is added by name when the rule is saved.
                    trigger.zoneID =
                        zones.first { $0.builtInPreset == preset }?.id ?? EditorZones.presetID(preset)
                case .custom(let id): trigger.zoneID = id
                }
            })
    }

    private var gestureKind: Binding<GestureKind?> {
        Binding(
            get: { GestureKind(trigger.gesture) },
            set: { kind in
                guard let kind, kind != GestureKind(trigger.gesture) else { return }
                // One change, so the rule is saved once and never in between.
                var updated = trigger
                updated.gesture = kind.gesture(from: trigger.gesture)
                if updated.fingers < kind.minimumFingers { updated.fingers = kind.minimumFingers }
                trigger = updated
            })
    }
}

/// The parameters of the chosen gesture (docs/07 §3.2 item 5).
struct GestureParameters: View {
    @Binding var gesture: ConfigModel.Gesture

    var body: some View {
        switch gesture {
        case .swipe(let direction):
            DirectionCompass(direction: Binding(get: { direction }, set: { gesture = .swipe(direction: $0) }))
        case .edgeSwipe(let edge, let direction):
            Picker(
                "Edge", selection: Binding(get: { edge }, set: { gesture = .edgeSwipe(edge: $0, direction: direction) })
            ) {
                ForEach(ConfigModel.Edge.allCases, id: \.self) { Text(RulePresentation.title($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            DirectionCompass(
                direction: Binding(get: { direction }, set: { gesture = .edgeSwipe(edge: edge, direction: $0) }))
        case .slide(let axis, let invert):
            Picker("Axis", selection: Binding(get: { axis }, set: { gesture = .slide(axis: $0, invert: invert) })) {
                Text("Vertical ↕").tag(ConfigModel.Axis.vertical)
                Text("Horizontal ↔").tag(ConfigModel.Axis.horizontal)
            }
            .pickerStyle(.segmented)
            Toggle("Invert", isOn: Binding(get: { invert }, set: { gesture = .slide(axis: axis, invert: $0) }))
        case .pinch(let direction, let continuous):
            Picker(
                "Direction",
                selection: Binding(get: { direction }, set: { gesture = .pinch(direction: $0, continuous: continuous) })
            ) {
                Text("In").tag(PinchDirection.inward)
                Text("Out").tag(PinchDirection.outward)
            }
            .pickerStyle(.segmented)
            Toggle(
                "Continuous",
                isOn: Binding(get: { continuous }, set: { gesture = .pinch(direction: direction, continuous: $0) }))
        case .rotate(let direction, let continuous):
            Picker(
                "Direction",
                selection: Binding(
                    get: { direction }, set: { gesture = .rotate(direction: $0, continuous: continuous) })
            ) {
                Text("Clockwise ↻").tag(RotateDirection.clockwise)
                Text("Counter-clockwise ↺").tag(RotateDirection.counterClockwise)
            }
            .pickerStyle(.segmented)
            Toggle(
                "Continuous",
                isOn: Binding(get: { continuous }, set: { gesture = .rotate(direction: direction, continuous: $0) }))
        case .tipTap(let side):
            Picker("Side", selection: Binding(get: { side }, set: { gesture = .tipTap(side: $0) })) {
                Text("Left").tag(Side.left)
                Text("Right").tag(Side.right)
            }
            .pickerStyle(.segmented)
        case .longPress(let interval):
            Toggle(
                "Repeat while held",
                isOn: Binding(get: { interval != nil }, set: { gesture = .longPress(repeatIntervalMs: $0 ? 300 : nil) })
            )
            if let interval {
                Stepper(
                    value: Binding(get: { interval }, set: { gesture = .longPress(repeatIntervalMs: $0) }),
                    in: 50...5000, step: 50
                ) {
                    LabeledContent("Repeat every", value: "\(interval) ms")
                }
            }
        case .longClick(let interval):
            Toggle(
                "Repeat while held",
                isOn: Binding(get: { interval != nil }, set: { gesture = .longClick(repeatIntervalMs: $0 ? 300 : nil) })
            )
            if let interval {
                Stepper(
                    value: Binding(get: { interval }, set: { gesture = .longClick(repeatIntervalMs: $0) }),
                    in: 50...5000, step: 50
                ) {
                    LabeledContent("Repeat every", value: "\(interval) ms")
                }
            }
        case .tap, .doubleTap, .click, .doubleClick, .unsupported:
            EmptyView()
        }
    }
}

/// An 8-way arrow compass; the diagonals make a swipe 8-way (docs/07 §3.2).
struct DirectionCompass: View {
    @Binding var direction: Direction
    private let grid: [[Direction?]] = [
        [.upLeft, .up, .upRight], [.left, nil, .right], [.downLeft, .down, .downRight],
    ]

    var body: some View {
        LabeledContent("Direction") {
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            if let value = grid[row][column] {
                                Button {
                                    direction = value
                                } label: {
                                    Image(symbol: RulePresentation.symbol(.swipe(direction: value)))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.bordered)
                                .tint(direction == value ? .accentColor : nil)
                                .background(
                                    direction == value ? Color.accentColor.opacity(0.25) : .clear,
                                    in: .rect(cornerRadius: 6)
                                )
                                .accessibilityLabel(Text(RulePresentation.title(value.rawValue)))
                                .accessibilityAddTraits(direction == value ? .isSelected : [])
                            } else {
                                Image("mt.hand")
                                    .frame(width: 22, height: 22)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Direction"))
    }
}

/// Zone IDs for presets that are not declared in the file yet.
enum EditorZones {
    /// The ID a preset gets when a rule names it (docs/06 §8).
    static func presetID(_ preset: ZonePreset) -> UUID {
        ZoneLookup.presetID(preset)
    }
}

#Preview("Trigger") {
    @Previewable @State var trigger = Trigger(
        fingers: 2, zoneID: Zone.preset(.rightEdge).id, gesture: .swipe(direction: .up))
    Form {
        TriggerSection(trigger: $trigger, zones: [Zone.preset(.rightEdge)])
    }
    .formStyle(.grouped)
    .environment(PreviewData.context())
    .frame(width: 480, height: 520)
}
