import AppKit
import ConfigModel
import SwiftUI
import SystemIntegration

/// Permissions (docs/07 §7, docs/09 §1): a card per permission with its state, what it enables,
/// Open System Settings and Re-check. While visible it re-reads the state every 2 s.
struct PermissionsPane: View {
    @Environment(EditorContext.self) private var context
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    var body: some View {
        let permissions = context.runtime?.permissions
        let ignoresTyping = context.settings.ignoreAfterTypingMs > 0
        Form {
            PermissionCard(
                title: "Accessibility", symbol: "accessibility", status: permissions?.accessibility,
                purpose: "Lets Magic Touch click, type, press media keys, move windows, and stop scrolling inside "
                    + "your gesture zones. Without it gestures are recognized but their actions are skipped.",
                identifier: "permission-accessibility"
            ) {
                if permissions?.accessibility != .granted {
                    Button("Ask Again") { coordinator?.requestAccessibility() }
                        .help("Shows the system prompt, which adds Magic Touch to the list")
                }
                Button("Open System Settings") { PermissionCenter.openAccessibilitySettings() }
                if permissions?.accessibility != .granted {
                    Button("Show App in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .help("Drag Magic Touch into the Accessibility list if it isn't there")
                }
            }
            PermissionCard(
                title: "Input Monitoring", symbol: "keyboard",
                status: ignoresTyping || permissions?.inputMonitoring == .granted ? permissions?.inputMonitoring : nil,
                purpose: "Only needed for \"Ignore gestures after typing\" (Settings ▸ Gestures): Magic Touch notes "
                    + "when a key is pressed, never which one.",
                identifier: "permission-inputMonitoring"
            ) {
                Button("Open System Settings") { PermissionCenter.openInputMonitoringSettings() }
            }
            PermissionCard(
                title: "Automation", symbol: "applescript", status: nil,
                purpose: "Asked by macOS the first time an AppleScript action controls another app. It can't be "
                    + "checked ahead of time; a refused script shows an error in the log.",
                identifier: "permission-automation"
            ) {
                Button("Open System Settings") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
                    {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Section {
                Button("Re-check") { permissions?.refresh() }
                    .accessibilityIdentifier("recheckPermissions")
            } footer: {
                Text("macOS ties these permissions to this copy of the app. `mtctl doctor` checks them too.")
            }
        }
        .task {
            // Refresh while the pane is visible (docs/07 §7).
            while !Task.isCancelled {
                permissions?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// One permission: icon, name, state, purpose and its buttons.
struct PermissionCard<Actions: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    /// The state, or `nil` for "not needed yet" or "can't be checked".
    let status: PermissionStatus?
    let purpose: String
    let identifier: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title).font(.headline)
                        Spacer()
                        PermissionBadge(status: status)
                    }
                    Text(LocalizedStringKey(purpose)).font(.callout).foregroundStyle(.secondary)
                    HStack { actions() }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }
}

/// ✅ Granted, ⚠️ Missing, ➖ Not needed yet.
struct PermissionBadge: View {
    let status: PermissionStatus?

    var body: some View {
        switch status {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .missing:
            Label("Missing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .unknown, nil:
            Label("Not needed yet", systemImage: "minus.circle").foregroundStyle(.secondary)
        }
    }
}

#Preview("Permissions") {
    PermissionsPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 560, height: 620)
}
