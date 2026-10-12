import MagicTouchRuntime
import RuleEditing
import SwiftUI

/// The status menu: the v1.0 menu (docs/07 §0.2) plus, since G5, Profiles, Settings and the
/// Permissions screen (docs/07 §9.1).
struct MenuBarMenu: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let runtime = coordinator.runtime
        Toggle("Enabled", isOn: Binding(get: { runtime.isEnabled }, set: { runtime.setEnabled($0) }))
            .keyboardShortcut("e")
        if runtime.isPaused, let until = runtime.pausedUntil {
            Text("Paused until \(until.formatted(date: .omitted, time: .shortened))")
        }
        Menu("Pause") {
            Button("For 15 Minutes") { runtime.pause(until: Date().addingTimeInterval(15 * 60)) }
            Button("For 1 Hour") { runtime.pause(until: Date().addingTimeInterval(60 * 60)) }
            Button("Until Tomorrow") {
                let tomorrow = Calendar.current.startOfDay(for: Date().addingTimeInterval(24 * 60 * 60))
                runtime.pause(until: tomorrow)
            }
            if runtime.isPaused {
                Divider()
                Button("Resume") { runtime.pause(until: nil) }
            }
        }
        Toggle(
            "Dry Run (log gestures, don't run actions)",
            isOn: Binding(get: { runtime.menuDryRun }, set: { runtime.setDryRun($0) }))

        Divider()

        Menu("Profiles") {
            ForEach(coordinator.editor.profiles) { profile in
                Toggle(
                    profile.name,
                    isOn: Binding(
                        get: { profile.enabled },
                        set: { coordinator.editor.model.updateProfile(profile.id, ProfileChange(enabled: $0)) }))
            }
            Divider()
            Button("Edit Profiles…") { coordinator.openProfiles() }
        }
        Menu("Recent") {
            if runtime.recentTriggers.isEmpty {
                Text("No gestures yet")
            }
            ForEach(runtime.recentTriggers.prefix(5)) { record in
                Text(recentTitle(record))
            }
            Divider()
            Button("Show Log…") { coordinator.showLog() }
        }
        if !runtime.issues.isEmpty {
            Menu("⚠ Issues (\(runtime.issues.count))") {
                ForEach(runtime.issues) { issue in
                    Button(issue.message) { coordinator.fix(issue) }
                }
            }
        }
        if !runtime.permissions.isAccessibilityGranted {
            Button("Accessibility Permission Missing…") { coordinator.openSettings(.permissions) }
        }

        Divider()

        Button("Edit Rules…") {
            coordinator.editor.sidebar = .allRules
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Settings…") {
            coordinator.editor.showSettings()
            openWindow(id: "main")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("Gesture Cheat Sheet") {
            openWindow(id: "cheatsheet")
            NSApp.activate()
        }
        Button("Open Config") { coordinator.openConfig() }
            .keyboardShortcut("o")
        Button("Reveal Config in Finder") { coordinator.revealConfig() }
        Button("Reload Config") { runtime.reloadConfig() }
            .keyboardShortcut("r")
        Button("Show Log") { coordinator.showLog() }
            .keyboardShortcut("l")

        Divider()

        Toggle(
            "Launch at Login",
            isOn: Binding(get: { coordinator.launchesAtLogin }, set: { coordinator.setLaunchAtLogin($0) }))
        if coordinator.loginItem == .requiresApproval {
            Button("Approve Launch at Login in System Settings…") { coordinator.openLoginItems() }
        }
        Button("Check for Updates…") { coordinator.updater.checkForUpdates() }
            .disabled(coordinator.updater.isConfigured && !coordinator.updater.canCheckForUpdates)
        Button("About Magic Touch") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        Button("Quit Magic Touch") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// "Middle Click — 3-finger tap — 2s ago (dry run)".
    private func recentTitle(_ record: TriggerRecord) -> String {
        let ago = RelativeDateTimeFormatter().localizedString(for: record.date, relativeTo: Date())
        let suffix = record.dryRun ? " " + String(localized: "(dry run)") : (record.ok ? "" : " ⚠")
        return "\(record.ruleName) — \(record.gesture) — \(ago)\(suffix)"
    }
}
