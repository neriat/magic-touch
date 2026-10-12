import ConfigModel
import RuleEditing
import SwiftUI
import UniformTypeIdentifiers

/// The rules list (docs/07 §3.1): grouped by profile, with search, multi-select, a context menu
/// and drag to reorder or to move between profiles.
struct RulesListView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        @Bindable var model = context.model
        let entries = context.visibleEntries()
        Group {
            if context.snapshot == nil {
                ContentUnavailableView(
                    "config.json can't be edited", systemImage: "exclamationmark.triangle",
                    description: Text(context.model.fileError ?? ""))
            } else if context.snapshot?.entries.isEmpty == true {
                EmptyRulesView()
            } else if entries.isEmpty {
                ContentUnavailableView.search(text: context.search)
            } else {
                List(selection: $model.selection) {
                    ForEach(sections(entries), id: \.profile.id) { section in
                        Section {
                            ProfileRows(profile: section.profile, rows: section.rows)
                        } header: {
                            Label(section.profile.name, systemImage: ProfileStyle.symbol(section.profile))
                        }
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("rulesList")
                .onDeleteCommand { context.model.delete(context.model.selection) }
            }
        }
        .navigationTitle("Rules")
    }

    /// The visible rows grouped by profile, in profile order.
    private func sections(_ entries: [RuleEntry]) -> [(profile: Profile, rows: [RuleEntry])] {
        context.profiles.compactMap { profile in
            let rows = entries.filter { $0.profileID == profile.id }
            guard !rows.isEmpty || context.sidebar == .profile(profile.id) else { return nil }
            return (profile, rows)
        }
    }
}

/// The rows of one profile, reorderable, and a drop target for rules from other profiles.
private struct ProfileRows: View {
    @Environment(EditorContext.self) private var context
    let profile: Profile
    let rows: [RuleEntry]

    var body: some View {
        let searching = !context.search.trimmingCharacters(in: .whitespaces).isEmpty
        ForEach(rows) { entry in
            RuleRow(entry: entry)
                .tag(entry.id)
                .itemProvider { entry.ruleID.map { NSItemProvider(object: $0.uuidString as NSString) } }
                .contextMenu { RuleContextMenu(entry: entry) }
        }
        .onMove(
            perform: searching
                ? nil
                : { offsets, destination in
                    context.model.reorder(rows: rows.map(\.id), from: offsets, to: destination)
                }
        )
        .onInsert(of: [.plainText]) { _, providers in
            Task { @MainActor in
                var ids: Set<UUID> = []
                for provider in providers {
                    if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                        let string = (text as? String) ?? (text as? Data).flatMap { String(bytes: $0, encoding: .utf8) }
                        if let id = string.flatMap(UUID.init(uuidString:)) { ids.insert(id) }
                    }
                }
                if !ids.isEmpty { context.model.move(ids, toProfile: profile.id) }
            }
        }
    }
}

/// One row: switch, name, trigger chip, action and badges.
struct RuleRow: View {
    @Environment(EditorContext.self) private var context
    let entry: RuleEntry

    var body: some View {
        HStack(spacing: 10) {
            if let rule = entry.rule {
                Toggle(
                    "Enabled",
                    isOn: Binding(
                        get: { rule.enabled },
                        set: { context.model.setEnabled($0, ruleIDs: [rule.id]) })
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel(Text("Enable \(rule.name)"))
            } else {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
                    .frame(width: 28)
                    .accessibilityLabel(Text("Invalid"))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .lineLimit(1)
                    .foregroundStyle(entry.rule?.enabled == false ? .secondary : .primary)
                if let rule = entry.rule, let zones = context.snapshot?.config.zones {
                    HStack(spacing: 8) {
                        Text(RulePresentation.triggerChip(rule.trigger, zones: zones))
                            .monospacedDigit()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                        Label(
                            RulePresentation.actionLabel(rule.action),
                            systemImage: rule.icon ?? RulePresentation.symbol(rule.action)
                        )
                        .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if let error = entry.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            RuleBadges(entry: entry)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rule.\(entry.name)")
    }
}

/// The badges of a row: conflict, dry run, fired recently (docs/07 §3.1).
struct RuleBadges: View {
    @Environment(EditorContext.self) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let entry: RuleEntry

    var body: some View {
        HStack(spacing: 4) {
            if let rule = entry.rule {
                if context.flaggedRules.contains(rule.id) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help("Conflict")
                        .accessibilityLabel(Text("Conflict"))
                }
                if rule.dryRun {
                    Image(systemName: "testtube.2")
                        .foregroundStyle(.purple)
                        .help("Dry run: recognized, but the action doesn't run")
                        .accessibilityLabel(Text("Dry run"))
                }
                if context.firedRecently.contains(rule.id) {
                    Image(systemName: "bolt.fill")
                        .foregroundStyle(.orange)
                        .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                        .accessibilityLabel(Text("Fired"))
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: entry.ruleID.map { context.firedRecently.contains($0) })
        .font(.caption)
    }
}

/// The row context menu (docs/07 §3.1): acts on the selection when the row is part of it.
struct RuleContextMenu: View {
    @Environment(EditorContext.self) private var context
    let entry: RuleEntry

    var body: some View {
        let model = context.model
        let targets = model.selection.contains(entry.id) ? model.selection : [entry.id]
        let ruleIDs = Set(
            targets.compactMap { id -> UUID? in
                if case .rule(let ruleID) = id { return ruleID }
                return nil
            })
        if !ruleIDs.isEmpty {
            Button("Duplicate") { model.duplicate(ruleIDs) }
            if ruleIDs.count == 1, let id = ruleIDs.first {
                Button("Test") { Task { await context.test(id) } }
            }
            Button("Enable") { model.setEnabled(true, ruleIDs: ruleIDs) }
            Button("Disable") { model.setEnabled(false, ruleIDs: ruleIDs) }
            Menu("Move to Profile") {
                ForEach(context.profiles) { profile in
                    Button(profile.name) { model.move(ruleIDs, toProfile: profile.id) }
                }
            }
            Divider()
        }
        Button("Delete", role: .destructive) { model.delete(targets) }
    }
}

/// No rules at all (docs/07 §3.1).
struct EmptyRulesView: View {
    @Environment(EditorContext.self) private var context

    var body: some View {
        ContentUnavailableView {
            Label("No rules yet", systemImage: "rectangle.and.hand.point.up.left")
        } description: {
            Text("Add the Starter Pack, or make your own rule.")
        } actions: {
            Button("Add Starter Pack") { context.model.addStarterPack() }
                .buttonStyle(.glassProminent)
            Button("New Rule") { context.model.newRule() }
        }
    }
}

#Preview("Rules list") {
    RulesListView()
        .environment(PreviewData.context())
        .frame(width: 380, height: 500)
}

#Preview("Empty") {
    EmptyRulesView()
        .environment(PreviewData.context(config: #"{"schemaVersion": 1, "rules": []}"#))
        .frame(width: 380, height: 400)
}
