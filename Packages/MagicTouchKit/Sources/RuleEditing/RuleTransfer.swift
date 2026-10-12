import ConfigModel
import ConfigStore
import Foundation

/// A script an imported file would run, for the security review sheet (docs/06 §5).
public struct ScriptReview: Sendable, Hashable, Identifiable {
    /// The row's identity.
    public var id: String { "\(ruleName)#\(index)" }
    /// The rule that runs it.
    public var ruleName: String
    /// "AppleScript" or "Shell".
    public var kind: String
    /// The source or command.
    public var source: String
    /// Its position among the rule's scripts.
    public var index: Int
}

/// What a `.magictouch` file holds, before it is imported.
public struct ImportPreview: Sendable {
    /// The rules that load.
    public var rules: [Rule]
    /// The rules that don't load (they are not imported).
    public var skipped: [SkippedRule]
    /// Every AppleScript and shell script the rules run.
    public var scripts: [ScriptReview]
    /// The file as loaded.
    public var config: MagicTouchConfig
}

/// How an import treats the rules already in `config.json`.
public enum ImportMode: Sendable, Hashable {
    /// Add the imported rules after the existing ones.
    case add
    /// Delete every existing rule first (zones and profiles stay).
    case replaceAll
}

/// Import and export of rules as `.magictouch` files (docs/06 §5): the config format with
/// `"kind": "ruleExport"`, the rules plus the zones and profiles they use.
public enum RuleTransfer {
    /// Why a transfer cannot be made.
    public typealias Failure = ConfigDocument.EditError

    /// The `"kind"` of an export file.
    public static let kind = "ruleExport"
    /// The file extension.
    public static let fileExtension = "magictouch"
    /// The uniform type identifier, conforming to `public.json`.
    public static let typeIdentifier = "com.magictouch.rules"

    // MARK: Export

    /// The `.magictouch` file for the rules `ruleIDs` (every rule that loads when `nil`). Rules
    /// keep their IDs and refer to zones and profiles by name; the zones and profiles they use
    /// are included with their IDs.
    public static func export(_ ruleIDs: Set<UUID>? = nil, from snapshot: EditorSnapshot) throws(Failure) -> Data {
        let config = snapshot.config
        let entries = snapshot.entries.filter { entry in
            guard let rule = entry.rule else { return false }
            return ruleIDs?.contains(rule.id) ?? true
        }
        guard !entries.isEmpty else { throw Failure("there are no rules to export") }
        var zones: [Zone] = []
        var profiles: [Profile] = []
        var rules: [OrderedJSON] = []
        for entry in entries {
            guard let rule = entry.rule else { continue }
            var object = snapshot.document.rules[safe: entry.index]?.object ?? [:]
            var trigger = object["trigger"]?.object ?? [:]
            trigger.removeValue(forKey: "zoneID")
            trigger.removeValue(forKey: "zone")
            if let zone = ZoneLookup.zone(rule.trigger.zoneID, in: config.zones) {
                trigger["zone"] = .string(zone.name)
                if !zones.contains(where: { $0.id == zone.id }) { zones.append(zone) }
            }
            object["trigger"] = .object(trigger)
            object.removeValue(forKey: "profileID")
            object.removeValue(forKey: "profile")
            if let profile = config.profiles.first(where: { $0.id == rule.profileID }), !ProfileEdits.isDefault(profile)
            {
                object["profile"] = .string(profile.name)
                if !profiles.contains(where: { $0.id == profile.id }) { profiles.append(profile) }
            }
            rules.append(OrderedJSON.merge(.object(object), template: nil))
        }
        let file = OrderedJSON.object([
            ("kind", .string(kind)),
            ("schemaVersion", .number(Double(MagicTouchConfig.currentSchemaVersion))),
            ("zones", .array(zones.map { OrderedJSON.merge(zoneJSON($0, id: $0.id), template: nil) })),
            ("profiles", .array(profiles.map { OrderedJSON.merge(profileJSON($0, id: $0.id), template: nil) })),
            ("rules", .array(rules)),
        ])
        return Data((JSONTextWriter.block(file, indent: 0, expandTop: true) + "\n").utf8)
    }

    // MARK: Import

    /// Reads a `.magictouch` file (or a whole `config.json`) without importing it.
    public static func preview(_ data: Data) throws(Failure) -> ImportPreview {
        guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
            throw Failure("the file is not a Magic Touch rules file (not a JSON object)")
        }
        if let kind = root["kind"], kind as? String != Self.kind {
            throw Failure("the file is not a Magic Touch rules file (kind \(kind))")
        }
        guard root["rules"] is [Any] else { throw Failure("the file has no rules") }
        let loaded: LoadedConfig
        do {
            loaded = try ConfigLoader.load(data: data)
        } catch {
            throw Failure("the file can't be read: \(error.description)")
        }
        let found = loaded.config.rules.flatMap { rule in
            Self.scripts(in: rule.action).enumerated().map { index, script in
                ScriptReview(ruleName: rule.name, kind: script.kind, source: script.source, index: index)
            }
        }
        return ImportPreview(
            rules: loaded.config.rules, skipped: loaded.skippedRules, scripts: found, config: loaded.config)
    }

    /// Imports the rules of `data` into the file of `snapshot`. Zones with the same name and
    /// rectangle are merged, zones with a taken name are renamed ("Knob 2"), profiles with the
    /// same name are merged, and IDs and rule names that clash get new ones. Returns the file and
    /// the names of the imported rules.
    public static func importRules(_ data: Data, mode: ImportMode, into snapshot: EditorSnapshot) throws(Failure)
        -> (data: Data, names: [String])
    {
        let incoming = try preview(data)
        guard !incoming.rules.isEmpty else { throw Failure("the file has no rules that load") }
        var document = snapshot.document
        if mode == .replaceAll, document.ruleCount > 0 {
            try document.removeRules(at: IndexSet(0..<document.ruleCount))
        }
        var merge = ImportMerge(snapshot: snapshot, mode: mode)
        let usedZones = Set(incoming.rules.compactMap(\.trigger.zoneID))
        for zone in incoming.config.zones where usedZones.contains(zone.id) {
            try merge.add(zone, to: &document)
        }
        let usedProfiles = Set(incoming.rules.map(\.profileID))
        for profile in incoming.config.profiles where usedProfiles.contains(profile.id) {
            try merge.add(profile, to: &document)
        }
        let (objects, names) = merge.rules(incoming.rules)
        try document.insertRules(objects)
        return (document.data, names)
    }

    // MARK: Helpers

    /// The AppleScript and shell scripts `action` runs, at any depth.
    public static func scripts(in action: Action) -> [(kind: String, source: String)] {
        switch action {
        case .appleScript(let source): [("AppleScript", source)]
        case .shell(let command, _, _): [("Shell", command)]
        case .sequence(let steps, _): steps.flatMap { scripts(in: $0) }
        case .stepped(let increase, let decrease): scripts(in: increase) + scripts(in: decrease)
        default: []
        }
    }

    static func zoneJSON(_ zone: Zone, id: UUID?) -> JSONValue {
        var object: [String: JSONValue] = [
            "name": .string(zone.name), "rect": ZoneEdits.json(zone.rect), "color": .string(zone.color.hex),
        ]
        if let id { object["id"] = .string(id.uuidString) }
        if let preset = zone.builtInPreset { object["builtInPreset"] = .string(preset.rawValue) }
        return .object(object)
    }

    static func profileJSON(_ profile: Profile, id: UUID?) -> JSONValue {
        var object: [String: JSONValue] = [
            "name": .string(profile.name), "scope": ProfileEdits.json(profile.scope, raw: nil),
        ]
        if let id { object["id"] = .string(id.uuidString) }
        if !profile.enabled { object["enabled"] = .bool(false) }
        return .object(object)
    }
}
