import AppKit
import ConfigModel
import RuleEditing
import SwiftUI
import UniformTypeIdentifiers

/// A `.magictouch` file waiting for the import review sheet (docs/06 §5).
struct PendingImport: Identifiable {
    let id = UUID()
    /// The file name.
    let name: String
    /// The file contents.
    let data: Data
    /// What it holds.
    let preview: ImportPreview
}

extension UTType {
    /// `.magictouch` rule files (docs/06 §1), conforming to JSON.
    static let magicTouchRules = UTType(exportedAs: RuleTransfer.typeIdentifier, conformingTo: .json)
}

extension EditorContext {
    /// File ▸ Export Rules… (all rules, `nil`) or Export Selected Rules… (docs/06 §5).
    func exportRules(_ ruleIDs: Set<UUID>? = nil) {
        guard let snapshot else { return }
        let data: Data
        do {
            data = try RuleTransfer.export(ruleIDs, from: snapshot)
        } catch {
            model.lastError = "Export: \(error.description)"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.magicTouchRules]
        panel.canCreateDirectories = true
        let single = ruleIDs?.count == 1 ? ruleIDs?.first.flatMap { id in snapshot.entry(for: id)?.name } : nil
        panel.nameFieldStringValue = "\(single ?? String(localized: "Magic Touch Rules")).\(RuleTransfer.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            runtime?.activity.write(
                "EDITOR", "Exported \(ruleIDs?.count ?? snapshot.config.rules.count) rule(s) to \(url.path)")
        } catch {
            model.lastError = "Export: \(error.localizedDescription)"
        }
    }

    /// File ▸ Import Rules…: picks a file and opens the review sheet.
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.magicTouchRules, .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        beginImport(url)
    }

    /// Reads `url` and shows the review sheet, or the reason it can't be imported.
    func beginImport(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let preview = try RuleTransfer.preview(data)
            sidebar = .allRules
            pendingImport = PendingImport(name: url.lastPathComponent, data: data, preview: preview)
        } catch let error as RuleTransfer.Failure {
            model.lastError = "Import: \(error.description)"
        } catch {
            model.lastError = "Import: \(error.localizedDescription)"
        }
    }
}

/// The import sheet: what the file holds, every script it would run (the security review), and
/// "Add to existing" or "Replace all" (docs/06 §5).
struct ImportReviewSheet: View {
    let pending: PendingImport
    let done: () -> Void
    @Environment(EditorContext.self) private var context
    @State private var mode = ImportMode.add
    @State private var reviewed = false

    var body: some View {
        let preview = pending.preview
        VStack(alignment: .leading, spacing: 12) {
            Text("Import \(pending.name)").font(.title2)
            Text("\(preview.rules.count) rule(s): \(preview.rules.map(\.name).joined(separator: ", "))")
                .font(.callout)
                .lineLimit(3)
            if !preview.skipped.isEmpty {
                Label(
                    "\(preview.skipped.count) rule(s) can't be read and won't be imported: "
                        + preview.skipped.map(\.name).joined(separator: ", "),
                    systemImage: "exclamationmark.octagon"
                )
                .font(.callout)
                .foregroundStyle(.red)
            }
            if !preview.scripts.isEmpty { scripts(preview.scripts) }
            Picker("Rules already in Magic Touch", selection: $mode) {
                Text("Add to existing").tag(ImportMode.add)
                Text("Replace all").tag(ImportMode.replaceAll)
            }
            .pickerStyle(.radioGroup)
            .accessibilityIdentifier("importMode")
            HStack {
                Text("A backup of config.json is made first.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { done() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .add ? "Import" : "Replace All") {
                    context.model.importRules(pending.data, mode: mode)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!preview.scripts.isEmpty && !reviewed)
                .accessibilityIdentifier("confirmImport")
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func scripts(_ scripts: [ScriptReview]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                "This file runs scripts on your Mac. Read each one before you import it.",
                systemImage: "exclamationmark.shield.fill"
            )
            .foregroundStyle(.orange)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(scripts) { script in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(script.ruleName) — \(script.kind)").font(.caption.weight(.semibold))
                            Text(script.source)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                                .background(.quaternary, in: .rect(cornerRadius: 6))
                        }
                    }
                }
            }
            .frame(maxHeight: 220)
            Toggle("I've read these scripts and trust them", isOn: $reviewed)
                .accessibilityIdentifier("scriptsReviewed")
        }
    }
}

#Preview("Import review") {
    let data = Data(
        #"""
        {"kind": "ruleExport", "rules": [
          {"name": "Say Hi", "trigger": {"fingers": 4, "gesture": "tap"},
           "action": {"type": "shell", "command": "say hi"}},
          {"name": "Beep", "trigger": {"fingers": 5, "gesture": "tap"},
           "action": {"type": "appleScript", "source": "beep"}}
        ]}
        """#.utf8)
    let preview = (try? RuleTransfer.preview(data))
    return Group {
        if let preview {
            ImportReviewSheet(pending: PendingImport(name: "Friends.magictouch", data: data, preview: preview)) {}
        }
    }
    .environment(PreviewData.context())
}
