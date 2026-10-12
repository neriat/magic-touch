import AppKit
import ConfigModel
import SwiftUI

/// Advanced: the log level, the config file and log, diagnostics, and Reset (docs/07 §6).
struct AdvancedPane: View {
    @Environment(EditorContext.self) private var context
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?
    @State private var confirmingReset = false

    var body: some View {
        Form {
            Section {
                Picker("Log level", selection: context.setting(\.logLevel, "Change Log Level")) {
                    Text("Debug (also gestures that didn't match)").tag(LogLevel.debug)
                    Text("Info").tag(LogLevel.info)
                    Text("Notice (no missed gestures or steps)").tag(LogLevel.notice)
                    Text("Errors (start, config and issues only)").tag(LogLevel.error)
                }
                .accessibilityIdentifier("logLevel")
                Button("Show Log") { coordinator?.showLog() }
            } header: {
                Text("Log")
            } footer: {
                Text("The level decides what goes into magictouch.log; the system log always gets everything.")
            }
            Section("Config") {
                LabeledContent("config.json") {
                    Text(context.model.store.url.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                HStack {
                    Button("Open Config Folder") {
                        NSWorkspace.shared.open(context.model.store.url.deletingLastPathComponent())
                    }
                    Button("Edit config.json") { NSWorkspace.shared.open(context.model.store.url) }
                }
            }
            Section {
                Button("Export Diagnostics…") { coordinator?.exportDiagnostics() }
                    .disabled(coordinator == nil)
            } header: {
                Text("Diagnostics")
            } footer: {
                Text(
                    "A zip for bug reports, like `mtctl doctor --export`: the doctor report, your config with "
                        + "scripts redacted, the status and the last two hours of logs.")
            }
            Section {
                Button("Reset Magic Touch…", role: .destructive) { confirmingReset = true }
                    .disabled(coordinator == nil)
                    .accessibilityIdentifier("resetMagicTouch")
            } footer: {
                Text("Replaces your rules, zones, profiles and settings with the Starter Pack. A backup is kept.")
            }
        }
        .confirmationDialog("Reset Magic Touch?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Back Up and Reset", role: .destructive) { coordinator?.resetMagicTouch() }
        } message: {
            Text(
                "config.json is copied to the Backups folder, then replaced with the Starter Pack. Magic Touch is "
                    + "turned on, any pause and dry run end, and the welcome guide opens at the next launch. Launch "
                    + "at Login, permissions and your trackpad settings are not changed.")
        }
    }
}

#Preview("Advanced") {
    AdvancedPane()
        .formStyle(.grouped)
        .environment(PreviewData.context())
        .frame(width: 560, height: 560)
}
