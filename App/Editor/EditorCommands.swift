import AppKit
import RuleEditing
import SwiftUI

/// The main menu commands for the rule editor (docs/07 §9.2, the G1 subset).
struct EditorCommands: Commands {
    let editor: EditorContext
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Edit Rules…") { open() }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Rule") {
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
        }
        CommandGroup(after: .sidebar) {
            Button("Rules") { editor.sidebar = .allRules }
                .keyboardShortcut("1")
            Button("Zones") { editor.sidebar = .zones }
                .keyboardShortcut("2")
        }
        CommandMenu("Rules") {
            let model = editor.model
            let ruleIDs = model.selectedRuleIDs
            Button("Duplicate") { model.duplicate(ruleIDs) }
                .keyboardShortcut("d")
                .disabled(ruleIDs.isEmpty)
            Button("Enable") { model.setEnabled(true, ruleIDs: ruleIDs) }
                .disabled(ruleIDs.isEmpty)
            Button("Disable") { model.setEnabled(false, ruleIDs: ruleIDs) }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(ruleIDs.isEmpty)
            Button("Go Live") { ruleIDs.forEach { model.goLive($0) } }
                .disabled(model.selectedRule?.dryRun != true)
            Divider()
            Button("Delete") { model.delete(model.selection) }
                .disabled(model.selection.isEmpty)
            Divider()
            Button("Add Starter Pack") { model.addStarterPack() }
                .disabled(editor.snapshot == nil)
            Button("Open config.json") { NSWorkspace.shared.open(model.store.url) }
        }
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
