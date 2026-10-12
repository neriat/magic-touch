import ConfigModel
import ConfigStore
import Foundation

/// The zone edits of the Zones screen (docs/07 §4), saved like rule edits: from the file on
/// disk, validated, backed up, with undo.
extension RuleEditorModel {
    /// The zone named `name` (ignoring case) in the current file.
    public func zone(named name: String) -> Zone? {
        snapshot?.config.zones.first { $0.name.lowercased() == name.lowercased() }
    }

    /// Adds a custom zone (named "Zone N" unless `name` is given) and returns it.
    @discardableResult
    public func createZone(name: String? = nil, rect: NormRect, color: HexColor? = nil) -> Zone? {
        var created: String?
        let after = perform("New Zone") { snapshot in
            let result = try ZoneEdits.create(name: name, rect: rect, color: color, in: snapshot)
            created = result.name
            return result.data
        }
        guard let after, let created else { return nil }
        return after.config.zones.first { $0.name == created }
    }

    /// Adds a preset zone to the file with its default rectangle.
    @discardableResult
    public func addPreset(_ preset: ZonePreset) -> Zone? {
        let after = perform("Add \(preset.defaultName)") { try ZoneEdits.addPreset(preset, in: $0) }
        return after?.config.zones.first { $0.builtInPreset == preset }
    }

    /// Changes a zone's name, rectangle or color and returns it as saved (a rename can change a
    /// zone's name-derived ID).
    @discardableResult
    public func updateZone(_ zoneID: UUID, _ change: ZoneChange, actionName: String = "Edit Zone") -> Zone? {
        let after = perform(actionName) { try ZoneEdits.update(zoneID, change, in: $0) }
        guard let zones = after?.config.zones else { return nil }
        guard let name = change.name?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return ZoneLookup.zone(zoneID, in: zones)
        }
        return zones.first { $0.name.lowercased() == name.lowercased() }
    }

    /// Puts a preset zone back to its default rectangle.
    @discardableResult
    public func resetPreset(_ zoneID: UUID) -> Zone? {
        let after = perform("Reset Preset") { try ZoneEdits.resetPreset(zoneID, in: $0) }
        return after?.config.zones.first { $0.id == zoneID }
    }

    /// Deletes a zone; the rules that use it go to the whole pad or another zone, or the delete
    /// is refused. Returns whether it was deleted.
    @discardableResult
    public func deleteZone(_ zoneID: UUID, reassign: ZoneReassignment) -> Bool {
        perform("Delete Zone") { try ZoneEdits.delete(zoneID, reassign: reassign, in: $0) } != nil
    }

    /// Draws a new zone and makes rule `ruleID` use it, in one edit (option-drag on the rule
    /// editor's canvas, docs/07 §3.2). `rule` is the rule as the editor shows it. Returns the
    /// new zone.
    @discardableResult
    public func createZone(rect: NormRect, assigningTo rule: Rule, replacing ruleID: UUID) -> Zone? {
        let environment = store.environment
        let wasSelected = selection.contains(.rule(ruleID))
        var zoneName: String?
        var index: Int?
        let after = perform("New Zone") { snapshot in
            let created = try ZoneEdits.create(rect: rect, in: snapshot)
            let middle = try EditorSnapshot(data: created.data, environment: environment)
            guard let zone = middle.config.zones.first(where: { $0.name == created.name }),
                let entry = middle.entry(for: ruleID), let old = entry.rule
            else { throw ConfigDocument.EditError("the rule no longer exists (config.json changed)") }
            zoneName = created.name
            index = entry.index
            var updated = rule
            updated.trigger.zoneID = zone.id
            if updated.name == old.name, Self.hasGeneratedName(old, zones: middle.config.zones) {
                updated.name = middle.uniqueName(
                    RulePresentation.autoName(for: updated, zones: middle.config.zones), excluding: entry.index)
            }
            return try RuleEdits.update(updated, replacing: ruleID, in: middle)
        }
        guard let after, let zoneName else { return nil }
        let newID = after.entries.first { $0.index == index }?.ruleID ?? ruleID
        if wasSelected, newID != ruleID {
            selection.remove(.rule(ruleID))
            selection.insert(.rule(newID))
        }
        return after.config.zones.first { $0.name == zoneName }
    }
}
