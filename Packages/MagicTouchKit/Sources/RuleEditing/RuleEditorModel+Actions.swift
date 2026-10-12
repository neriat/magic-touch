import ConfigModel
import ConfigStore
import Foundation

extension RuleEditorModel {
    /// Saves `rule` in place of the loaded rule `ruleID`. While the rule still has its generated
    /// name, the name follows the trigger and action. Returns the rule's ID afterwards (a rule
    /// without an explicit `"id"` gets a new one when its name changes).
    @discardableResult
    public func update(_ rule: Rule, replacing ruleID: UUID, actionName: String = "Edit Rule") -> UUID? {
        guard let old = snapshot?.entry(for: ruleID)?.rule else { return nil }
        var rule = rule
        if let snapshot, rule.name == old.name, Self.hasGeneratedName(old, zones: snapshot.config.zones) {
            let index = snapshot.entry(for: ruleID)?.index
            rule.name = snapshot.uniqueName(
                RulePresentation.autoName(for: rule, zones: snapshot.config.zones), excluding: index)
        }
        let wasSelected = selection.contains(.rule(ruleID))
        var index: Int?
        let after = perform(actionName) { fresh in
            index = fresh.entry(for: ruleID)?.index
            return try RuleEdits.update(rule, replacing: ruleID, in: fresh)
        }
        guard let after else { return nil }
        let newID = after.entries.first { $0.index == index }?.ruleID ?? ruleID
        if wasSelected, newID != ruleID {
            selection.remove(.rule(ruleID))
            selection.insert(.rule(newID))
        }
        return newID
    }

    /// Whether `rule` still has a name the editor generated ("New Rule", or its auto name).
    nonisolated public static func hasGeneratedName(_ rule: Rule, zones: [Zone]) -> Bool {
        let auto = RulePresentation.autoName(for: rule, zones: zones)
        let name = rule.name
        if name == auto || name.hasPrefix(auto + " ") && Int(name.dropFirst(auto.count + 1)) != nil { return true }
        return name == newRuleName
            || (name.hasPrefix(newRuleName + " ") && Int(name.dropFirst(newRuleName.count + 1)) != nil)
    }

    /// The name of a rule made with New Rule.
    nonisolated public static let newRuleName = "New Rule"

    /// Turns the rules on or off.
    public func setEnabled(_ enabled: Bool, ruleIDs: Set<UUID>) {
        perform(enabled ? "Enable" : "Disable") { try RuleEdits.setEnabled(enabled, ruleIDs: ruleIDs, in: $0) }
    }

    /// Clears dry run ("Go Live", docs/07 §3.2).
    public func goLive(_ ruleID: UUID) {
        guard var rule = snapshot?.entry(for: ruleID)?.rule else { return }
        rule.dryRun = false
        update(rule, replacing: ruleID, actionName: "Go Live")
    }

    /// Deletes the rows.
    public func delete(_ ids: Set<RuleEntry.ID>) {
        guard !ids.isEmpty else { return }
        if perform(ids.count == 1 ? "Delete Rule" : "Delete Rules", { try RuleEdits.delete(ids, in: $0) }) != nil {
            selection.subtract(ids)
        }
    }

    /// Duplicates the rules and selects the copies.
    public func duplicate(_ ruleIDs: Set<UUID>) {
        var copies: [UUID] = []
        let after = perform("Duplicate") { snapshot in
            let result = try RuleEdits.duplicate(ruleIDs: ruleIDs, in: snapshot)
            copies = result.ids
            return result.data
        }
        if after != nil, !copies.isEmpty { selection = Set(copies.map { .rule($0) }) }
    }

    /// Moves the rules to a profile.
    public func move(_ ruleIDs: Set<UUID>, toProfile profileID: UUID) {
        perform("Move to Profile") { try RuleEdits.move(ruleIDs: ruleIDs, toProfile: profileID, in: $0) }
    }

    /// Reorders the rows of one profile (drag in the list).
    public func reorder(rows: [RuleEntry.ID], from offsets: IndexSet, to destination: Int) {
        perform("Reorder Rules") { try RuleEdits.reorder(rows: rows, from: offsets, to: destination, in: $0) }
    }

    /// Adds a new rule in dry run with sensible defaults and selects it (docs/07 §3.2).
    @discardableResult
    public func newRule(profileID: UUID? = nil) -> UUID? {
        guard let snapshot else { return nil }
        let profile =
            profileID ?? snapshot.config.profiles.first { $0.name == ConfigLoader.defaultProfileName }?.id
            ?? StableID.profile(ConfigLoader.defaultProfileName)
        var rule = Rule(
            id: UUID(), name: Self.newRuleName, enabled: true, dryRun: true, profileID: profile,
            trigger: Trigger(fingers: 3, gesture: .doubleTap), action: .none)
        rule.name = RulePresentation.autoName(for: rule, zones: snapshot.config.zones)
        var newID: UUID?
        let after = perform("New Rule") { snapshot in
            let result = try RuleEdits.insert(rule, in: snapshot)
            newID = result.id
            return result.data
        }
        guard after != nil, let newID else { return nil }
        selection = [.rule(newID)]
        return newID
    }

    /// Adds the Starter Pack rules that are missing.
    public func addStarterPack() {
        let system = systemGestures()
        perform("Add Starter Pack") { try RuleEdits.addStarterPack(system: system, in: $0) }
    }

    /// Adds or changes a custom zone.
    @discardableResult
    public func setZone(name: String, rect: NormRect) -> Zone? {
        let after = perform("Edit Zone") { try RuleEdits.setZone(name: name, rect: rect, in: $0) }
        return after?.config.zones.first { $0.name.lowercased() == name.lowercased() }
    }
}
