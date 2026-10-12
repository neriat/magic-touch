import AppKit
import RuleEditing
import SwiftUI

/// The main menu (docs/07 §9.2). Commands that act on the window's selection read the focused
/// main window's editor (`FocusedValue`), so they are disabled when it isn't in front; the
/// others open the window when needed.
struct EditorCommands: Commands {
    let coordinator: AppCoordinator
    @FocusedValue(\.editorContext) private var focused
    @Environment(\.openWindow) private var openWindow

    private var editor: EditorContext { coordinator.editor }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                editor.showSettings()
                open()
            }
            .keyboardShortcut(",")
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { coordinator.updater.checkForUpdates() }
        }
        fileCommands
        CommandGroup(after: .pasteboard) {
            Button("Duplicate") { focused.map { $0.model.duplicate($0.model.selectedRuleIDs) } }
                .keyboardShortcut("d")
                .disabled(focused?.model.selectedRuleIDs.isEmpty ?? true)
        }
        CommandGroup(after: .sidebar) {
            Button("Rules") { show(.allRules) }.keyboardShortcut("1")
            Button("Zones") { show(.zones) }.keyboardShortcut("2")
            Button("Profiles") { show(.profiles) }.keyboardShortcut("3")
            Button("Settings") { show(.settings) }.keyboardShortcut("4")
            Button("Permissions") { show(.permissions) }.keyboardShortcut("5")
            Divider()
        }
        CommandMenu("Gestures") { gestureCommands }
        CommandGroup(replacing: .help) { helpCommands }
    }

    private var fileCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Rule") {
                editor.sidebar = editor.sidebar == .zones || editor.sidebar == .profiles ? .allRules : editor.sidebar
                editor.model.newRule(profileID: editor.selectedProfileForNewRule)
                open()
            }
            .keyboardShortcut("n")
            .disabled(editor.snapshot == nil)
            Button("New Zone") {
                editor.addZone()
                open()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(editor.snapshot == nil)
            Button("New Profile") {
                editor.addProfile()
                open()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(editor.snapshot == nil)
            Divider()
            Button("Import Rules…") {
                open()
                editor.chooseImport()
            }
            .keyboardShortcut("o")
            .disabled(editor.snapshot == nil)
            Button("Export Rules…") { editor.exportRules() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(editor.snapshot?.config.rules.isEmpty ?? true)
            Button("Export Selected Rules…") { focused.map { $0.exportRules($0.model.selectedRuleIDs) } }
                .disabled(focused?.model.selectedRuleIDs.isEmpty ?? true)
        }
    }

    @ViewBuilder private var gestureCommands: some View {
        let runtime = coordinator.runtime
        Toggle("Enable Magic Touch", isOn: Binding(get: { runtime.isEnabled }, set: { runtime.setEnabled($0) }))
            .keyboardShortcut("e")
        Toggle("Dry Run Mode", isOn: Binding(get: { runtime.menuDryRun }, set: { runtime.setDryRun($0) }))
            .keyboardShortcut("d", modifiers: [.command, .shift])
        Divider()
        let selected = focused?.model.selectedRule
        Button("Test Selected Rule") {
            guard let focused, let rule = selected else { return }
            Task { await focused.test(rule.id) }
        }
        .keyboardShortcut("t")
        .disabled(selected == nil)
        Button(selected?.enabled == false ? "Enable Selected Rule" : "Disable Selected Rule") {
            guard let focused else { return }
            let ids = focused.model.selectedRuleIDs
            let rules = ids.compactMap { focused.snapshot?.entry(for: $0)?.rule }
            focused.model.setEnabled(!rules.allSatisfy(\.enabled), ruleIDs: ids)
        }
        .keyboardShortcut("e", modifiers: [.command, .option])
        .disabled(focused?.model.selectedRuleIDs.isEmpty ?? true)
        Button("Go Live") { focused?.model.selectedRuleIDs.forEach { focused?.model.goLive($0) } }
            .disabled(selected?.dryRun != true)
        Button("Delete Selected Rules") { focused.map { $0.model.delete($0.model.selection) } }
            .disabled(focused?.model.selection.isEmpty ?? true)
        Divider()
        Button("Add Starter Pack…") {
            editor.model.addStarterPack()
            show(.allRules)
        }
        .disabled(editor.snapshot == nil)
        Button("Open config.json") { NSWorkspace.shared.open(editor.model.store.url) }
    }

    @ViewBuilder private var helpCommands: some View {
        Button("Magic Touch Help") { AppCoordinator.HelpLink.docs.map { _ = NSWorkspace.shared.open($0) } }
        Button("Gesture Cheat Sheet") {
            openWindow(id: "cheatsheet")
            NSApp.activate()
        }
        .keyboardShortcut("/", modifiers: [.command, .shift])
        Button("Release Notes") { AppCoordinator.HelpLink.releaseNotes.map { _ = NSWorkspace.shared.open($0) } }
        Button("Report an Issue…") { reportIssue() }
        Divider()
        Button("Open Logs") { coordinator.showLog() }
        Button("Show Onboarding") {
            openWindow(id: "onboarding")
            NSApp.activate()
        }
    }

    private func show(_ item: SidebarItem) {
        if item == .settings {
            editor.showSettings(editor.settingsPane == .permissions ? .general : editor.settingsPane)
        } else if item == .permissions {
            editor.showSettings(.permissions)
        } else {
            editor.sidebar = item
        }
        open()
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
    }

    /// Opens a new GitHub issue with instructions for attaching diagnostics.
    private func reportIssue() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let body = """
            **What happened**


            **What you expected**


            **Diagnostics:** Settings ▸ Advanced ▸ Export Diagnostics… (scripts are redacted), then drag the zip here.

            Magic Touch \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
            """
        guard
            var components = AppCoordinator.HelpLink.newIssue.flatMap({
                URLComponents(url: $0, resolvingAgainstBaseURL: false)
            })
        else { return }
        components.queryItems = [URLQueryItem(name: "body", value: body)]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }
}
