import ConfigModel
import ConfigStore
import Foundation

/// The bookkeeping of one import (docs/06 §5): which imported zone and profile IDs map to which
/// IDs in the target file, and which names and IDs are taken.
struct ImportMerge {
    private let snapshot: EditorSnapshot
    private var zones: [Zone]
    private var profiles: [Profile]
    private var declaredZones: Set<UUID>
    private var zoneMap: [UUID: UUID] = [:]
    private var profileMap: [UUID: UUID] = [:]
    private var ruleNames: Set<String>
    private var ruleIDs: Set<UUID>

    init(snapshot: EditorSnapshot, mode: ImportMode) {
        self.snapshot = snapshot
        zones = snapshot.config.zones
        profiles = snapshot.config.profiles
        declaredZones = snapshot.declaredZoneIDs
        ruleNames = mode == .add ? Set(snapshot.entries.map { $0.name.lowercased() }) : []
        ruleIDs = mode == .add ? Set(snapshot.config.rules.map(\.id)) : []
    }

    /// Maps `zone` to a zone with the same name and rectangle (or the same preset), or appends
    /// it to the file, renamed when its name is taken and with a new ID when its ID is.
    mutating func add(_ zone: Zone, to document: inout ConfigDocument) throws(ConfigDocument.EditError) {
        let sameName = zones.first { $0.name.lowercased() == zone.name.lowercased() }
        if let sameName, Self.sameRect(sameName.rect, zone.rect) {
            zoneMap[zone.id] = sameName.id
            return
        }
        if sameName == nil, let preset = zone.builtInPreset,
            let existing = zones.first(where: { $0.builtInPreset == preset }), Self.sameRect(existing.rect, zone.rect)
        {
            zoneMap[zone.id] = existing.id
            return
        }
        var copy = zone
        if sameName != nil
            || zones.contains(where: { $0.builtInPreset != nil && $0.builtInPreset == zone.builtInPreset })
        {
            copy.name = unique(zone.name, taken: Set(zones.map { $0.name.lowercased() }))
            copy.builtInPreset = nil
        }
        let writesID = Self.mostHaveIDs(document.zones)
        if zones.contains(where: { $0.id == copy.id }) { copy.id = UUID() }
        if !writesID { copy.id = StableID.zone(copy.name) }
        try document.appendZone(RuleTransfer.zoneJSON(copy, id: writesID ? copy.id : nil))
        zones.append(copy)
        declaredZones.insert(copy.id)
        zoneMap[zone.id] = copy.id
    }

    /// Maps `profile` to the profile with the same name, or appends it to the file.
    mutating func add(_ profile: Profile, to document: inout ConfigDocument) throws(ConfigDocument.EditError) {
        if let same = profiles.first(where: { $0.name.lowercased() == profile.name.lowercased() }) {
            profileMap[profile.id] = same.id
            return
        }
        var copy = profile
        let writesID = Self.mostHaveIDs(document.profiles)
        if profiles.contains(where: { $0.id == copy.id }) { copy.id = UUID() }
        if !writesID { copy.id = StableID.profile(copy.name) }
        try document.appendProfile(RuleTransfer.profileJSON(copy, id: writesID ? copy.id : nil))
        profiles.append(copy)
        profileMap[profile.id] = copy.id
    }

    /// The imported rules as objects for the target file, with their zones and profiles mapped
    /// and unique names and IDs; and their names.
    mutating func rules(_ incoming: [Rule]) -> ([JSONValue], [String]) {
        var config = snapshot.config
        config.zones = zones
        config.profiles = profiles
        let writer = RuleWriter(config: config, style: snapshot.style, declaredZoneIDs: declaredZones)
        let defaultProfile =
            profiles.first { ProfileEdits.isDefault($0) }?.id ?? StableID.profile(ConfigLoader.defaultProfileName)
        var objects: [JSONValue] = []
        var names: [String] = []
        for rule in incoming {
            var copy = rule
            copy.trigger.zoneID = rule.trigger.zoneID.map { zoneMap[$0] ?? $0 }
            copy.profileID = profileMap[rule.profileID] ?? defaultProfile
            copy.name = unique(rule.name, taken: ruleNames)
            if snapshot.style.usesRuleIDs {
                if ruleIDs.contains(copy.id) { copy.id = UUID() }
            } else {
                copy.id = StableID.rule(copy.name)
            }
            ruleNames.insert(copy.name.lowercased())
            ruleIDs.insert(copy.id)
            objects.append(writer.object(for: copy))
            names.append(copy.name)
        }
        return (objects, names)
    }

    /// `base`, or `base 2`, `base 3`, … when it is taken (`taken` is lowercased).
    private func unique(_ base: String, taken: Set<String>) -> String {
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    private static func sameRect(_ lhs: NormRect, _ rhs: NormRect) -> Bool {
        abs(lhs.x - rhs.x) < 1e-6 && abs(lhs.y - rhs.y) < 1e-6 && abs(lhs.width - rhs.width) < 1e-6
            && abs(lhs.height - rhs.height) < 1e-6
    }

    /// Whether most objects in `values` carry an `"id"`.
    private static func mostHaveIDs(_ values: [JSONValue]) -> Bool {
        let objects = values.compactMap(\.object)
        guard !objects.isEmpty else { return false }
        return Double(objects.filter { $0["id"] != nil }.count) > Double(objects.count) / 2
    }
}

extension RuleEditorModel {
    /// Imports a `.magictouch` file (docs/06 §5) and selects the imported rules. Returns their
    /// names, or `nil` when the import was refused.
    @discardableResult
    public func importRules(_ data: Data, mode: ImportMode) -> [String]? {
        var names: [String] = []
        let after = perform(mode == .add ? "Import Rules" : "Replace Rules") { snapshot in
            let result = try RuleTransfer.importRules(data, mode: mode, into: snapshot)
            names = result.names
            return result.data
        }
        guard let after else { return nil }
        let imported = Set(names)
        selection = Set(after.entries.filter { imported.contains($0.name) }.map(\.id))
        return names
    }
}
