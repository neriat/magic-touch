import AppKit
import ConfigModel
import KeyboardShortcuts
import RuleEditing
import SwiftUI

/// The content column of Settings: its panes (docs/07 §6, §7).
struct SettingsPaneList: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        List(
            selection: Binding(
                get: { context.sidebar == .permissions ? SettingsPane.permissions : context.settingsPane },
                set: { pane in if let pane { context.showSettings(pane) } })
        ) {
            ForEach(SettingsPane.allCases) { pane in
                Label(String(localized: pane.title), systemImage: pane.symbol)
                    .badge(pane == .permissions ? context.missingPermissions : 0)
                    .tag(pane)
                    .accessibilityIdentifier("settingsPane-\(pane.rawValue)")
            }
        }
        .navigationTitle("Settings")
    }
}

/// The detail column of Settings: the selected pane.
struct SettingsDetailView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let pane = context.sidebar == .permissions ? SettingsPane.permissions : context.settingsPane
        Group {
            switch pane {
            case .general: GeneralPane()
            case .feedback: FeedbackPane()
            case .gestures: GesturesPane()
            case .devices: DevicesPane()
            case .systemGestures: SystemGesturesPane()
            case .permissions: PermissionsPane()
            case .advanced: AdvancedPane()
            }
        }
        .formStyle(.grouped)
        .disabled(context.snapshot == nil && pane != .permissions)
        .navigationTitle(String(localized: pane.title))
    }
}

/// General: launch at login, icons, the global shortcut and updates.
struct GeneralPane: View {
    @Environment(EditorContext.self) private var context
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { coordinator?.launchesAtLogin ?? false },
                        set: { coordinator?.setLaunchAtLogin($0) })
                )
                .disabled(coordinator == nil)
                .accessibilityIdentifier("launchAtLogin")
                if coordinator?.loginItem == .requiresApproval {
                    LabeledContent {
                        Button("Open Login Items") { coordinator?.openLoginItems() }
                    } label: {
                        Label(
                            "Waiting for your approval in System Settings ▸ General ▸ Login Items",
                            systemImage: "exclamationmark.triangle")
                    }
                } else if coordinator?.loginItem == .notFound {
                    Text(
                        "This copy can't launch at login: it runs from a disk image or a translocated copy. "
                            + "Move Magic Touch to /Applications first."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Show menu bar icon", isOn: context.setting(\.showMenuBarIcon, "Show Menu Bar Icon"))
                    .accessibilityIdentifier("showMenuBarIcon")
                Toggle("Show Dock icon", isOn: context.setting(\.showDockIcon, "Show Dock Icon"))
                    .accessibilityIdentifier("showDockIcon")
            } header: {
                Text("Appearance")
            } footer: {
                Text("With the menu bar icon hidden, open Magic Touch again (from Finder or Spotlight) to get here.")
            }
            Section {
                KeyboardShortcuts.Recorder("Turn Magic Touch on or off", name: .toggleMagicTouch)
            } header: {
                Text("Shortcut")
            } footer: {
                Text("Works everywhere. The shortcut is stored with your preferences, not in config.json.")
            }
            Section {
                let updater = coordinator?.updater
                Toggle(
                    "Check for updates automatically",
                    isOn: Binding(
                        get: { updater?.checksAutomatically ?? false },
                        set: { updater?.checksAutomatically = $0 })
                )
                .disabled(updater?.isConfigured != true)
                Button("Check Now") { updater?.checkForUpdates() }
                    .disabled(updater?.isConfigured == true && updater?.canCheckForUpdates == false)
            } header: {
                Text("Updates")
            } footer: {
                if coordinator?.updater.isConfigured != true {
                    Text("Updates are off for this copy: it is a local build without an update signing key.")
                }
            }
        }
    }
}

/// Feedback: the HUD, haptics and sound (docs/05 §3).
struct FeedbackPane: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        Form {
            Section {
                Toggle("Show the HUD when a gesture fires", isOn: context.setting(\.hud.enabled))
                    .accessibilityIdentifier("hudEnabled")
                Picker("Position", selection: context.setting(\.hud.position)) {
                    Text("Bottom").tag(HUDSettings.Position.bottom)
                    Text("Top").tag(HUDSettings.Position.top)
                    Text("Near the pointer").tag(HUDSettings.Position.nearCursor)
                }
                Picker("Size", selection: context.setting(\.hud.size)) {
                    Text("Small").tag(HUDSettings.Size.small)
                    Text("Regular").tag(HUDSettings.Size.regular)
                    Text("Large").tag(HUDSettings.Size.large)
                }
                Toggle("Show dry-run gestures", isOn: context.setting(\.hud.showDryRun))
                Toggle("Show errors", isOn: context.setting(\.hud.showErrors))
            } header: {
                Text("HUD")
            } footer: {
                Text(
                    "Volume, brightness and keyboard backlight rules show the macOS HUD instead, unless a rule turns "
                        + "the Magic Touch HUD on in its Feedback section.")
            }
            Section("Other Feedback") {
                Toggle("Haptic feedback", isOn: context.setting(\.haptics))
                    .accessibilityIdentifier("haptics")
                Text("Force Touch trackpads tick when a gesture fires.").font(.caption).foregroundStyle(.secondary)
                Toggle("Sound", isOn: context.setting(\.sound))
                    .accessibilityIdentifier("sound")
            }
        }
    }
}

#Preview("Settings") {
    let context = PreviewData.context()
    context.sidebar = .settings
    return NavigationSplitView {
        SettingsPaneList()
    } detail: {
        SettingsDetailView()
    }
    .environment(context)
    .frame(width: 820, height: 600)
}

#Preview("Feedback") {
    FeedbackPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 520, height: 520)
}
