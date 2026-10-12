import ConfigModel
import ConfigStore
import RuleEditing
import SwiftUI
import SystemIntegration
import TouchCore

/// Devices: the trackpads the runtime knows (docs/07 §6). It only reads the device manager's
/// list: nothing here opens, starts or stops a device. Turning one off saves
/// `settings.disabledDeviceIDs`; the runtime then unregisters its frame callback.
struct DevicesPane: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let devices = context.runtime?.touchSource?.devices ?? []
        Form {
            Section {
                if devices.isEmpty {
                    Text("No trackpad found.").foregroundStyle(.secondary)
                }
                ForEach(devices) { device in
                    DeviceRow(
                        device: device,
                        enabled: Binding(
                            get: { !context.settings.disabledDeviceIDs.contains(device.id) },
                            set: { on in
                                context.model.updateSettings(on ? "Turn On Trackpad" : "Turn Off Trackpad") {
                                    $0.disabledDeviceIDs.removeAll { $0 == device.id }
                                    if !on { $0.disabledDeviceIDs.append(device.id) }
                                }
                            }))
                }
            } header: {
                Text("Trackpads")
            } footer: {
                Text(
                    "A trackpad that is off keeps working normally for macOS; Magic Touch just ignores its touches.")
            }
        }
    }
}

/// One trackpad: name, kind, size, whether Magic Touch listens, and its switch.
private struct DeviceRow: View {
    let device: DeviceInfo
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.isBuiltIn ? "laptopcomputer" : "rectangle.and.hand.point.up.left")
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                Text(details).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Use", isOn: $enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(Text("Use \(device.name)"))
        }
        .accessibilityElement(children: .contain)
    }

    private var details: String {
        let kind = device.isBuiltIn ? String(localized: "Built-in") : String(localized: "Bluetooth or USB")
        let size = device.surfaceSizeMM.map { "\(Int($0.x.rounded())) × \(Int($0.y.rounded())) mm" }
        let state = device.isRunning ? String(localized: "listening") : String(localized: "not listening")
        return [kind, size, state].compactMap { $0 }.joined(separator: " · ")
    }
}

/// System Gestures: the built-in trackpad gestures, read from the trackpad preferences, with the
/// rules that collide with them (docs/09 §4). Read-only: Magic Touch never changes them.
struct SystemGesturesPane: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let gestures = context.runtime?.systemGestures ?? SystemGestureReader.read()
        let conflicts = context.conflicts.filter { $0.kind == .duplicatesBuiltIn }
        Form {
            Section {
                ForEach(gestures) { gesture in
                    let clashes = conflicts.filter { $0.systemGesture?.id == gesture.id }
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: gesture.enabled ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(gesture.enabled ? .green : .secondary)
                            .accessibilityLabel(Text(gesture.enabled ? "On" : "Off"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gesture.title)
                            Text(subtitle(gesture)).font(.caption).foregroundStyle(.secondary)
                            ForEach(clashes, id: \.self) { conflict in
                                Label(
                                    "Conflicts with \"\(conflict.ruleName)\"",
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption)
                                .foregroundStyle(.orange)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Built-in Trackpad Gestures")
            } footer: {
                Text(
                    "Mission Control, Spaces, Launchpad and Notification Center gestures can't be blocked while a "
                        + "rule runs. Turn the built-in gesture off if a rule uses the same fingers and movement.")
            }
            Section {
                HStack {
                    Button("Open Trackpad Settings") { PermissionCenter.openTrackpadSettings() }
                    Button("Read Again") { context.runtime?.refreshConflicts() }
                        .help("Read the trackpad settings again after changing them")
                }
            }
        }
    }

    private func subtitle(_ gesture: SystemGesture) -> String {
        let fingers = String(localized: "\(gesture.fingers) fingers")
        let blocking =
            gesture.suppressible
            ? String(localized: "blocked while a rule owns the gesture") : String(localized: "can't be blocked")
        return "\(fingers) · \(blocking) · \(gesture.settingsPath)"
    }
}

#Preview("Devices") {
    DevicesPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 520, height: 300)
}

#Preview("System gestures") {
    SystemGesturesPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 560, height: 640)
}
