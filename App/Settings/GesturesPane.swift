import ConfigModel
import RuleEditing
import SwiftUI
import SystemIntegration

/// Gestures: every global threshold, palm rejection and ignore-after-typing (docs/07 §6, docs/04 §5.1).
struct GesturesPane: View {
    @Environment(EditorContext.self) private var context
    @State private var confirmingReset = false

    var body: some View {
        Form {
            ForEach(ThresholdSetting.Group.allCases) { group in
                Section(LocalizedStringKey(group.rawValue)) {
                    ForEach(SettingsCatalog.thresholds.filter { $0.group == group }) { setting in
                        ThresholdRow(setting: setting)
                    }
                    if group == .movement {
                        Picker("Swipes fire", selection: context.setting(\.thresholds.swipeFireMode)) {
                            Text("As soon as they are long enough").tag(SwipeFireMode.onThreshold)
                            Text("When the fingers lift").tag(SwipeFireMode.onLift)
                        }
                        Toggle("Faster slides take bigger steps", isOn: context.setting(\.thresholds.slideAcceleration))
                    }
                    if group == .palms {
                        Toggle("Palm rejection", isOn: context.setting(\.palmRejection))
                            .accessibilityIdentifier("palmRejection")
                    }
                }
            }
            typingSection
            Section {
                Button("Reset All to Defaults…", role: .destructive) { confirmingReset = true }
                    .accessibilityIdentifier("resetGestures")
            } footer: {
                Text("Rules with their own thresholds (Advanced in the rule editor) keep them.")
            }
        }
        .confirmationDialog(
            "Reset every gesture setting to its default?", isPresented: $confirmingReset, titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) { context.model.resetGestureSettings() }
        } message: {
            Text("Thresholds, palm rejection and ignore-after-typing go back to their defaults.")
        }
    }

    private var typingSection: some View {
        let milliseconds = context.settings.ignoreAfterTypingMs
        let permission = context.runtime?.permissions.inputMonitoring
        return Section {
            Picker("Ignore gestures after typing", selection: context.setting(\.ignoreAfterTypingMs)) {
                ForEach(choices(including: milliseconds), id: \.self) { value in
                    Text(value == 0 ? "Off" : "\(value) ms").tag(value)
                }
            }
            .accessibilityIdentifier("ignoreAfterTyping")
            LabeledContent("Input Monitoring") {
                HStack {
                    PermissionBadge(status: permission)
                    if permission != .granted {
                        Button("Open Settings") { PermissionCenter.openInputMonitoringSettings() }
                    }
                }
            }
        } header: {
            Text("Typing")
        } footer: {
            Text(
                "Stops a palm resting on the trackpad while you type from triggering gestures. It needs Input "
                    + "Monitoring for Magic Touch.")
        }
    }

    private func choices(including current: Int) -> [Int] {
        Array(Set(SettingsCatalog.ignoreAfterTypingChoices + [current])).sorted()
    }
}

/// One threshold: a slider, the value as a number you can type, and a help popover.
struct ThresholdRow: View {
    let setting: ThresholdSetting
    @Environment(EditorContext.self) private var context
    @State private var dragging: Double?
    @State private var showsHelp = false

    var body: some View {
        let stored = context.settings.thresholds[keyPath: setting.keyPath]
        let isDefault = abs(stored - Thresholds.defaults[keyPath: setting.keyPath]) < 1e-9
        let shown = dragging ?? stored
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(LocalizedStringKey(setting.title))
                Button {
                    showsHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("About \(setting.title)"))
                .popover(isPresented: $showsHelp) {
                    Text(LocalizedStringKey(setting.help)).padding().frame(width: 260)
                }
                Spacer()
                TextField(
                    "Value",
                    value: Binding(
                        get: { setting.displayValue(shown) }, set: { save(setting.value(fromDisplay: $0)) }),
                    format: .number.precision(.fractionLength(0...2))
                )
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
                .accessibilityIdentifier("threshold-\(setting.id)")
                Text(setting.fieldSuffix).foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
                if !isDefault {
                    Button("Default") { save(Thresholds.defaults[keyPath: setting.keyPath]) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            Slider(
                value: Binding(get: { shown }, set: { dragging = $0 }), in: setting.range,
                onEditingChanged: { editing in
                    guard !editing, let dragging else { return }
                    self.dragging = nil
                    save((dragging * 1000).rounded() / 1000)
                }
            )
            .accessibilityLabel(Text(LocalizedStringKey(setting.title)))
            .accessibilityValue(Text(setting.format(shown)))
            .accessibilityIdentifier("slider-\(setting.id)")
        }
    }

    private func save(_ value: Double) {
        guard abs(value - context.settings.thresholds[keyPath: setting.keyPath]) > 1e-9 else { return }
        let keyPath = setting.keyPath
        context.model.updateSettings("Change \(setting.title)") { $0.thresholds[keyPath: keyPath] = value }
    }
}

#Preview("Gestures") {
    GesturesPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 560, height: 760)
}
