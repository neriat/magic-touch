import ConfigModel
import RuleEditing
import SwiftUI

/// Edits a zone's rectangle as numbers, or adds a custom zone (drawing zones is G2, docs/07 §4).
/// Values are percentages of the pad, origin bottom-left.
struct ZoneEditorPopover: View {
    @Environment(EditorContext.self) private var context
    /// The zone to edit, or `nil` to add a new one.
    let zone: Zone?
    /// Called with the saved zone (or `nil` when cancelled).
    let done: (Zone?) -> Void

    @State private var isNew: Bool
    @State private var name: String
    @State private var x: Double
    @State private var y: Double
    @State private var width: Double
    @State private var height: Double

    init(zone: Zone?, done: @escaping (Zone?) -> Void) {
        self.zone = zone
        self.done = done
        let rect = zone?.rect ?? NormRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
        _isNew = State(initialValue: zone == nil)
        _name = State(initialValue: zone?.name ?? "")
        _x = State(initialValue: rect.x * 100)
        _y = State(initialValue: rect.y * 100)
        _width = State(initialValue: rect.width * 100)
        _height = State(initialValue: rect.height * 100)
    }

    var body: some View {
        Form {
            Section {
                if isNew {
                    TextField("Name", text: $name, prompt: Text("Volume Knob"))
                        .accessibilityIdentifier("zoneName")
                } else {
                    LabeledContent("Zone", value: name)
                }
                field("X", $x)
                field("Y", $y)
                field("Width", $width)
                field("Height", $height)
            } header: {
                Text(isNew ? "New Zone" : "Edit Zone")
            } footer: {
                Text("Percent of the trackpad, measured from its bottom-left corner. At least 5% × 5%.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let error = context.model.lastError {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                if !isNew {
                    Button("New Zone…") {
                        isNew = true
                        name = ""
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 320)
    }

    private func field(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
            .monospacedDigit()
    }

    private func save() {
        let rect = NormRect(x: x / 100, y: y / 100, width: width / 100, height: height / 100)
        let saved =
            if let zone, !isNew {
                context.model.updateZone(zone.id, ZoneChange(rect: rect))
            } else {
                context.model.createZone(name: name, rect: rect)
            }
        if let saved { done(saved) }
    }
}

#Preview("Zone editor") {
    ZoneEditorPopover(zone: Zone.preset(.rightEdge)) { _ in }
        .environment(PreviewData.context())
}
