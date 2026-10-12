import ConfigModel
import ConfigStore
import RuleEditing
import SwiftUI

/// The rule's conflicts with other rules and the built-in gestures, with fixes (docs/07 §3.2
/// item 9).
struct RuleConflictsSection: View {
    @Environment(EditorContext.self) private var context
    let rule: Rule

    var body: some View {
        let items = ConflictItem.items(
            for: rule.id, conflicts: context.conflicts, rules: context.snapshot?.config.rules ?? [])
        if !items.isEmpty {
            Section("Conflicts") {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Label {
                            Text(item.message)
                        } icon: {
                            Image(systemName: icon(item.severity))
                                .foregroundStyle(item.severity == .info ? Color.secondary : Color.yellow)
                        }
                        .font(.callout)
                        HStack {
                            ForEach(item.fixes, id: \.self) { fix in
                                Button(title(fix)) { context.apply(fix) }
                                    .controlSize(.small)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }

    private func icon(_ severity: ConfigIssue.Severity) -> String {
        switch severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle"
        }
    }

    private func title(_ fix: ConflictItem.Fix) -> LocalizedStringKey {
        switch fix {
        case .disableRule(_, let name): "Disable \"\(name)\""
        case .openTrackpadSettings: "Open Trackpad Settings"
        }
    }
}

/// Test this rule, Run action now, Revert and Delete (docs/07 §3.2 item 10).
struct RuleFooter: View {
    @Environment(EditorContext.self) private var context
    let rule: Rule
    /// Whether the form shows an edit that was not saved (it was refused).
    let edited: Bool
    let revert: () -> Void
    @State private var confirmingDelete = false
    @State private var running = false

    var body: some View {
        Section {
            HStack {
                Button {
                    Task { await context.test(rule.id) }
                } label: {
                    Label("Test This Rule", systemImage: "play.circle")
                }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(context.testing.contains(rule.id))
                .accessibilityIdentifier("testRule")
                Button {
                    running = true
                    Task {
                        await context.run(rule.action, for: rule)
                        running = false
                    }
                } label: {
                    Label("Run Action Now", systemImage: "bolt")
                }
                .disabled(running)
                Spacer()
                if edited {
                    Button("Revert", action: revert)
                }
                Button("Delete", role: .destructive) { confirmingDelete = true }
                    .confirmationDialog("Delete \"\(rule.name)\"?", isPresented: $confirmingDelete) {
                        Button("Delete", role: .destructive) { context.model.delete([.rule(rule.id)]) }
                    } message: {
                        Text("You can undo this with ⌘Z.")
                    }
            }
            if context.testing.contains(rule.id) {
                ProgressView("Simulating…").controlSize(.small)
            } else if let outcome = context.testResults[rule.id] {
                Label(
                    outcome.message,
                    systemImage: outcome.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill"
                )
                .foregroundStyle(outcome.succeeded ? .green : .orange)
                .accessibilityIdentifier("testResult")
            }
            if let output = context.runResults[rule.id], !isScript {
                Text(output).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        } footer: {
            Text("Test plays the gesture through the engine without running the action, with every other rule in play.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var isScript: Bool {
        switch rule.action {
        case .appleScript, .shell: true
        default: false
        }
    }
}

#Preview("Footer") {
    Form {
        RuleFooter(rule: PreviewData.rule("Middle Click"), edited: true) {}
        RuleConflictsSection(rule: PreviewData.rule("Mission Control"))
    }
    .formStyle(.grouped)
    .environment(PreviewData.context())
    .frame(width: 520, height: 320)
}
