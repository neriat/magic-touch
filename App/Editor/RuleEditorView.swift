import ConfigModel
import RuleEditing
import SwiftUI

/// The rule inspector (docs/07 §3.2): one grouped form, top to bottom. Every change is saved
/// to config.json at once (text fields when they are submitted or lose focus); an edit that
/// would make the rule invalid is refused and the form shows why.
struct RuleEditorView: View {
    @Environment(EditorContext.self) private var context
    /// The rule as saved.
    let rule: Rule
    /// The rule as shown, including an edit that was refused.
    @State private var draft: Rule

    init(rule: Rule) {
        self.rule = rule
        _draft = State(initialValue: rule)
    }

    var body: some View {
        Form {
            if rule.dryRun { DryRunBanner(rule: rule) }
            Section {
                CommitTextField("Name", text: name, identifier: "ruleName")
                Toggle("Enabled", isOn: binding(\.enabled))
                    .accessibilityIdentifier("ruleEnabled")
            }
            TriggerSection(
                trigger: binding(\.trigger), zones: zones, aspectRatio: context.padAspectRatio,
                drawZone: { rect in context.model.createZone(rect: rect, assigningTo: draft, replacing: rule.id) },
                editZones: { context.showZones(selecting: draft.trigger.zoneID) })
            Section("Action") {
                ActionEditor(action: binding(\.action), rule: draft, depth: 0)
            }
            FeedbackSection(feedback: binding(\.feedback))
            AdvancedSection(rule: $draft, commit: { commit("Edit Advanced Settings") }, defaults: thresholds)
            RuleIssuesSection(rule: rule)
            RuleConflictsSection(rule: rule)
            RuleFooter(rule: rule, edited: draft != rule) { draft = rule }
        }
        .formStyle(.grouped)
        .onChange(of: rule) { _, saved in draft = saved }
        .navigationTitle(rule.name)
    }

    private var zones: [Zone] { context.snapshot?.config.zones ?? [] }

    private var thresholds: Thresholds { context.snapshot?.config.settings.thresholds ?? Thresholds() }

    /// The name, trimmed and saved on submit.
    private var name: Binding<String> {
        Binding(
            get: { draft.name },
            set: {
                draft.name = $0
                commit("Rename Rule")
            })
    }

    /// A binding into the draft that saves every change.
    private func binding<Value>(_ keyPath: WritableKeyPath<Rule, Value>) -> Binding<Value> {
        Binding(
            get: { draft[keyPath: keyPath] },
            set: { value in
                draft[keyPath: keyPath] = value
                commit("Edit Rule")
            })
    }

    private func commit(_ actionName: String) {
        guard draft != rule else { return }
        context.model.update(draft, replacing: rule.id, actionName: actionName)
    }
}

/// "This rule is in test mode" with Go Live (docs/07 §3.2).
private struct DryRunBanner: View {
    @Environment(EditorContext.self) private var context
    let rule: Rule

    var body: some View {
        Section {
            HStack {
                Label {
                    Text("This rule is in test mode — it won't run its action.")
                } icon: {
                    Image(systemName: "testtube.2").foregroundStyle(.purple)
                }
                Spacer()
                Button("Go Live") { context.model.goLive(rule.id) }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("goLive")
            }
        }
    }
}

/// A text field that saves when it is submitted or loses focus, not on every keystroke.
struct CommitTextField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    var identifier: String?
    var prompt: Text?
    @State private var local = ""
    @FocusState private var focused: Bool

    init(_ title: LocalizedStringKey, text: Binding<String>, identifier: String? = nil, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.identifier = identifier
        self.prompt = prompt
    }

    var body: some View {
        TextField(title, text: $local, prompt: prompt)
            .focused($focused)
            .onAppear { local = text }
            .onChange(of: text) { _, new in if !focused { local = new } }
            .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
            .onSubmit { save() }
            .accessibilityIdentifier(identifier ?? "")
    }

    private func save() {
        if local != text { text = local }
    }
}

/// The loader's warnings for this rule (unknown keys, apps that are not installed, …).
private struct RuleIssuesSection: View {
    @Environment(EditorContext.self) private var context
    let rule: Rule

    var body: some View {
        let issues = issues
        if !issues.isEmpty {
            Section("Notes") {
                ForEach(issues, id: \.self) { issue in
                    Label {
                        Text(verbatim: (issue.field.map { "\($0): " } ?? "") + issue.message)
                    } icon: {
                        Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "info.circle")
                            .foregroundStyle(issue.severity == .error ? .red : .secondary)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var issues: [ConfigIssueRow] {
        guard let snapshot = context.snapshot, let entry = snapshot.entry(for: rule.id) else { return [] }
        return snapshot.issues(forRuleAt: entry.index).map {
            ConfigIssueRow(severity: $0.severity == .error ? .error : .note, field: $0.field, message: $0.message)
        }
    }
}

/// A loader issue for display.
struct ConfigIssueRow: Hashable {
    enum Severity { case error, note }
    var severity: Severity
    var field: String?
    var message: String
}

/// A rule that did not load: its error, and a way to fix it in the file.
struct InvalidRuleView: View {
    @Environment(EditorContext.self) private var context
    let entry: RuleEntry

    var body: some View {
        ContentUnavailableView {
            Label(entry.name, systemImage: "exclamationmark.octagon")
        } description: {
            Text(entry.error ?? "This rule has an error.")
            Text("It stays in config.json but doesn't run. Fix it in the file, or delete it.")
        } actions: {
            Button("Open config.json") { NSWorkspace.shared.open(context.model.store.url) }
            Button("Delete", role: .destructive) { context.model.delete([entry.id]) }
        }
    }
}

/// Several rules selected: bulk enable, disable and delete (docs/07 §3.1).
struct MultipleSelectionView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        let model = context.model
        ContentUnavailableView {
            Label("\(model.selection.count) Rules Selected", systemImage: "square.stack")
        } actions: {
            HStack {
                Button("Enable") { model.setEnabled(true, ruleIDs: model.selectedRuleIDs) }
                Button("Disable") { model.setEnabled(false, ruleIDs: model.selectedRuleIDs) }
                Button("Duplicate") { model.duplicate(model.selectedRuleIDs) }
                Button("Delete", role: .destructive) { model.delete(model.selection) }
            }
        }
    }
}

#Preview("Rule editor — Volume Strip") {
    let context = PreviewData.context(selecting: "Volume Strip")
    return RuleEditorView(rule: context.model.selectedRule ?? PreviewData.rule("Volume Strip"))
        .environment(context)
        .frame(width: 520, height: 900)
}

#Preview("Rule editor — dry run") {
    let context = PreviewData.context(selecting: "Launch Terminal")
    return RuleEditorView(rule: context.model.selectedRule ?? PreviewData.rule("Launch Terminal"))
        .environment(context)
        .frame(width: 520, height: 900)
}

#Preview("Invalid rule") {
    let context = PreviewData.context()
    let entry = context.snapshot?.entries.first { $0.rule == nil }
    return Group {
        if let entry { InvalidRuleView(entry: entry) }
    }
    .environment(context)
    .frame(width: 520, height: 400)
}
