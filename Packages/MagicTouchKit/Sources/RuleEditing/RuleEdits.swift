import ConfigModel
import ConfigStore
import Foundation

/// The edits the rule editor makes, as pure functions from a snapshot to new file data.
public enum RuleEdits {
    /// Why an edit cannot be made.
    public typealias Failure = ConfigDocument.EditError

    /// Replaces the loaded rule `ruleID` with `rule`.
    public static func update(_ rule: Rule, replacing ruleID: UUID, in snapshot: EditorSnapshot) throws(Failure)
        -> Data
    {
        guard let entry = snapshot.entry(for: ruleID), let loaded = entry.rule else {
            throw Failure("the rule no longer exists (config.json changed)")
        }
        let trimmed = rule.name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw Failure("a rule needs a name") }
        if snapshot.entries.contains(where: { $0.index != entry.index && $0.name.lowercased() == trimmed.lowercased() })
        {
            throw Failure("another rule is already named \"\(trimmed)\"")
        }
        var rule = rule
        rule.name = trimmed
        if snapshot.document.rules[safe: entry.index]?.object?["id"] == nil {
            // Name-derived IDs follow the name; nothing to write.
            rule.id = StableID.rule(trimmed)
        }
        let raw = snapshot.document.rules[safe: entry.index]
        let object = snapshot.writer.object(for: rule, raw: raw, loaded: loaded)
        var document = snapshot.document
        try document.replaceRule(at: entry.index, with: object)
        return document.data
    }

    /// Turns the rules on or off.
    public static func setEnabled(_ enabled: Bool, ruleIDs: Set<UUID>, in snapshot: EditorSnapshot) throws(Failure)
        -> Data
    {
        var document = snapshot.document
        for entry in snapshot.entries {
            guard let rule = entry.rule, ruleIDs.contains(rule.id), rule.enabled != enabled else { continue }
            var changed = rule
            changed.enabled = enabled
            let object = snapshot.writer.object(
                for: changed, raw: snapshot.document.rules[safe: entry.index], loaded: rule)
            try document.replaceRule(at: entry.index, with: object)
        }
        return document.data
    }

    /// Moves the rules to `profileID`.
    public static func move(ruleIDs: Set<UUID>, toProfile profileID: UUID, in snapshot: EditorSnapshot)
        throws(Failure) -> Data
    {
        var document = snapshot.document
        for entry in snapshot.entries {
            guard let rule = entry.rule, ruleIDs.contains(rule.id), rule.profileID != profileID else { continue }
            var changed = rule
            changed.profileID = profileID
            let object = snapshot.writer.object(
                for: changed, raw: snapshot.document.rules[safe: entry.index], loaded: rule)
            try document.replaceRule(at: entry.index, with: object)
        }
        return document.data
    }

    /// Deletes the rows (valid or invalid).
    public static func delete(_ ids: Set<RuleEntry.ID>, in snapshot: EditorSnapshot) throws(Failure) -> Data {
        var document = snapshot.document
        let indices = IndexSet(snapshot.entries.filter { ids.contains($0.id) }.map(\.index))
        try document.removeRules(at: indices)
        return document.data
    }

    /// Adds `rule` after the rules of its profile (or at the end). Its name is made unique.
    public static func insert(_ rule: Rule, in snapshot: EditorSnapshot) throws(Failure) -> (data: Data, id: UUID) {
        var rule = rule
        rule.name = snapshot.uniqueName(rule.name)
        if !snapshot.style.usesRuleIDs { rule.id = StableID.rule(rule.name) }
        let object = snapshot.writer.object(for: rule)
        let position = snapshot.entries.last { $0.profileID == rule.profileID }.map { $0.index + 1 }
        var document = snapshot.document
        try document.insertRules([object], at: position)
        return (document.data, rule.id)
    }

    /// Duplicates the rules right after each original, named "… copy".
    public static func duplicate(ruleIDs: Set<UUID>, in snapshot: EditorSnapshot) throws(Failure)
        -> (data: Data, ids: [UUID])
    {
        var current = snapshot
        var ids: [UUID] = []
        for entry in snapshot.entries.reversed() {
            guard let rule = entry.rule, ruleIDs.contains(rule.id),
                let raw = current.document.rules[safe: entry.index]
            else { continue }
            var copy = rule
            copy.name = current.uniqueName("\(rule.name) copy")
            copy.id = current.style.usesRuleIDs ? UUID() : StableID.rule(copy.name)
            var object = raw.object ?? [:]
            object["name"] = .string(copy.name)
            if object["id"] != nil { object["id"] = .string(copy.id.uuidString) }
            var document = current.document
            try document.insertRules([.object(object)], at: entry.index + 1)
            current = try EditorSnapshot(data: document.data)
            ids.append(copy.id)
        }
        return (current.data, ids)
    }

    /// Moves rows of one profile: `offsets` (positions among `rows`) go before position
    /// `destination`, like `List.onMove`. The rows' slots in the file are reused, so rules of
    /// other profiles keep their places.
    public static func reorder(
        rows: [RuleEntry.ID], from offsets: IndexSet, to destination: Int, in snapshot: EditorSnapshot
    ) throws(Failure) -> Data {
        let indices = rows.compactMap { id in snapshot.entries.first { $0.id == id }?.index }
        guard indices.count == rows.count else { throw Failure("the rules changed; try again") }
        let order = reorderedSlots(indices, from: offsets, to: destination, total: snapshot.entries.count)
        var document = snapshot.document
        try document.reorderRules(order)
        return document.data
    }

    /// The new file order when the rules at `slots` (file indices, in display order) are moved
    /// like `List.onMove(offsets → destination)`: `result[i]` is the old index at `i`.
    public static func reorderedSlots(_ slots: [Int], from offsets: IndexSet, to destination: Int, total: Int)
        -> [Int]
    {
        var moved = slots
        let picked = offsets.sorted().map { slots[$0] }
        let before = offsets.filter { $0 < destination }.count
        for offset in offsets.sorted(by: >) { moved.remove(at: offset) }
        moved.insert(contentsOf: picked, at: max(0, min(destination - before, moved.count)))
        var order = Array(0..<total)
        for (slot, index) in zip(slots.sorted(), moved) { order[slot] = index }
        return order
    }

    /// Adds the Starter Pack rules whose names are not used yet (docs/01 §4). Rules that
    /// duplicate a built-in gesture that is on are added turned off.
    public static func addStarterPack(system: [SystemGesture], in snapshot: EditorSnapshot) throws(Failure) -> Data {
        let starter = StarterPack.config(system: system)
        let taken = Set(snapshot.entries.map { $0.name.lowercased() })
        var writerConfig = snapshot.config
        writerConfig.zones += starter.zones.filter { zone in !writerConfig.zones.contains { $0.id == zone.id } }
        let writer = RuleWriter(config: writerConfig, style: snapshot.style, declaredZoneIDs: snapshot.declaredZoneIDs)
        let defaultProfile =
            snapshot.config.profiles.first { $0.name == ConfigLoader.defaultProfileName }?.id
            ?? StableID.profile(ConfigLoader.defaultProfileName)
        let objects = starter.rules.filter { !taken.contains($0.name.lowercased()) }.map { rule in
            var rule = rule
            rule.profileID = defaultProfile
            return writer.object(for: rule)
        }
        guard !objects.isEmpty else { throw Failure("the Starter Pack rules are already there") }
        var document = snapshot.document
        try document.insertRules(objects)
        return document.data
    }
}
