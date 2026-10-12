import ConfigModel
import ConfigStore
import Foundation

/// What happens to the rules that use a zone when it is deleted (docs/07 §4).
public enum ZoneReassignment: Sendable, Hashable {
    /// Refuse to delete a zone that rules use.
    case refuse
    /// The rules use the whole pad.
    case wholePad
    /// The rules use another zone.
    case zone(UUID)
}

/// A change to a zone: each field that is not `nil` is set.
public struct ZoneChange: Sendable, Hashable {
    /// The new name. Rules that refer to the zone follow it.
    public var name: String?
    /// The new rectangle.
    public var rect: NormRect?
    /// The new color.
    public var color: HexColor?

    /// Creates a change.
    public init(name: String? = nil, rect: NormRect? = nil, color: HexColor? = nil) {
        self.name = name
        self.rect = rect
        self.color = color
    }
}

/// The zone edits of the Zones screen and the rule editor (docs/07 §4), as pure functions from a
/// snapshot to new file data. Like rule edits they change only the elements they touch
/// (docs/06 §1.2): the zone's own entry in `"zones"` and, when a zone is renamed or deleted, the
/// triggers of the rules that use it.
public enum ZoneEdits {
    /// Why an edit cannot be made.
    public typealias Failure = ConfigDocument.EditError

    /// The colors new zones cycle through.
    public static let palette: [HexColor] = [
        "#0A84FF", "#FF9F0A", "#30D158", "#BF5AF2", "#FF375F", "#64D2FF", "#FFD60A", "#5E5CE6", "#66D4CF",
        "#AC8E68", "#FF6482", "#8E8E93",
    ]

    /// The rectangle of a zone made with "+ Add".
    public static let defaultRect = NormRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)

    // MARK: Queries

    /// The rules (that loaded) whose trigger uses zone `zoneID`.
    public static func rules(using zoneID: UUID, in snapshot: EditorSnapshot) -> [RuleEntry] {
        snapshot.entries.filter { $0.rule?.trigger.zoneID == zoneID }
    }

    /// Whether the zone is declared in the file's `"zones"` array (a preset that rules only
    /// name is not).
    public static func isDeclared(_ zoneID: UUID, in snapshot: EditorSnapshot) -> Bool {
        snapshot.declaredZoneIDs.contains(zoneID)
    }

    /// A name for a new zone: "Zone 1", "Zone 2", …
    public static func newZoneName(in config: MagicTouchConfig) -> String {
        let taken = Set(config.zones.map { $0.name.lowercased() })
        var number = 1
        while taken.contains("zone \(number)") { number += 1 }
        return "Zone \(number)"
    }

    /// The first palette color no zone uses yet.
    public static func nextColor(in config: MagicTouchConfig) -> HexColor {
        let used = Set(config.zones.map { $0.color.hex.uppercased() })
        return palette.first { !used.contains($0.hex.uppercased()) } ?? palette[config.zones.count % palette.count]
    }

    // MARK: Validation

    /// `rect` rounded to 3 decimals, or an error when it leaves the pad or is smaller than
    /// 5% × 5% (docs/06 §3).
    public static func validated(_ rect: NormRect) throws(Failure) -> NormRect {
        let rounded = NormRect(x: round(rect.x), y: round(rect.y), width: round(rect.width), height: round(rect.height))
        let values = [rounded.x, rounded.y, rounded.width, rounded.height]
        let inside =
            values.allSatisfy(\.isFinite) && rounded.x >= 0 && rounded.y >= 0 && rounded.maxX <= 1.000_001
            && rounded.maxY <= 1.000_001
        guard inside else { throw Failure("a zone must lie within the trackpad (0–100%)") }
        guard rounded.width >= ZoneDragMath.minimumSize - 1e-9, rounded.height >= ZoneDragMath.minimumSize - 1e-9
        else { throw Failure("a zone must be at least 5% × 5%") }
        return rounded
    }

    /// `name` trimmed, or an error when it is empty, "Whole Pad", another zone's name or a
    /// preset's name (unless `zone` is that preset).
    public static func validatedName(_ name: String, for zone: Zone?, in config: MagicTouchConfig) throws(Failure)
        -> String
    {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure("a zone needs a name") }
        let lowered = trimmed.lowercased()
        guard lowered != "whole pad", lowered != "wholepad" else {
            throw Failure("\"Whole Pad\" means no zone; pick another name")
        }
        if config.zones.contains(where: { $0.id != zone?.id && $0.name.lowercased() == lowered }) {
            throw Failure("another zone is already named \"\(trimmed)\"")
        }
        if let preset = ZoneEdits.preset(named: trimmed), preset != zone?.builtInPreset {
            throw Failure("\"\(trimmed)\" is the name of a preset zone")
        }
        return trimmed
    }

    /// `color` if it is `#RRGGBB`.
    static func validated(_ color: HexColor) throws(Failure) -> HexColor {
        guard color.components != nil, color.hex.hasPrefix("#") else {
            throw Failure("a zone color must look like #FF9F0A")
        }
        return HexColor(color.hex.uppercased())
    }

    // MARK: Edits

    /// Adds a custom zone. Returns the file and the zone's name (`name`, or "Zone N").
    public static func create(
        name: String? = nil, rect: NormRect, color: HexColor? = nil, in snapshot: EditorSnapshot
    ) throws(Failure) -> (data: Data, name: String) {
        let config = snapshot.config
        let name = try validatedName(name ?? newZoneName(in: config), for: nil, in: config)
        let rect = try validated(rect)
        let color = try validated(color ?? nextColor(in: config))
        var object: [String: JSONValue] = [:]
        if usesZoneIDs(snapshot.document) { object["id"] = .string(UUID().uuidString) }
        object["name"] = .string(name)
        object["rect"] = json(rect)
        object["color"] = .string(color.hex)
        var document = snapshot.document
        try document.appendZone(.object(object))
        return (document.data, name)
    }

    /// Declares a preset zone with its default rectangle (Presets ▾).
    public static func addPreset(_ preset: ZonePreset, in snapshot: EditorSnapshot) throws(Failure) -> Data {
        if let existing = snapshot.config.zones.first(where: { $0.builtInPreset == preset }),
            isDeclared(existing.id, in: snapshot)
        {
            throw Failure("\"\(existing.name)\" is already in the zones list")
        }
        let raws = snapshot.document.zones
        let value: JSONValue
        if raws.allSatisfy({ $0.string != nil }) {
            value = .string(preset.rawValue)
        } else {
            var object: [String: JSONValue] = [:]
            if usesZoneIDs(snapshot.document) { object["id"] = .string(StableID.zone(preset.defaultName).uuidString) }
            object["name"] = .string(preset.defaultName)
            object["rect"] = json(preset.rect)
            object["color"] = .string(preset.defaultColor.hex)
            object["builtInPreset"] = .string(preset.rawValue)
            value = .object(object)
        }
        var document = snapshot.document
        try document.appendZone(value)
        return document.data
    }

    /// Changes zone `zoneID`: its name, rectangle or color. A preset stays a preset. Renaming
    /// rewrites the rules that refer to the zone by its old name (or by its name-derived ID).
    public static func update(_ zoneID: UUID, _ change: ZoneChange, in snapshot: EditorSnapshot) throws(Failure)
        -> Data
    {
        let config = snapshot.config
        guard let zone = ZoneLookup.zone(zoneID, in: config.zones) else {
            throw Failure("the zone no longer exists (config.json changed)")
        }
        let newName = try change.name.map { name throws(Failure) in try validatedName(name, for: zone, in: config) }
        let rect = try change.rect.map { rect throws(Failure) in try validated(rect) }
        let color = try change.color.map { color throws(Failure) in try validated(color) }
        let renamed = newName.map { $0 != zone.name } ?? false

        var document = snapshot.document
        let index = rawIndex(of: zone, in: document)
        var object = index.map { expanded(document.zones[$0]) } ?? undeclared(zone)
        if renamed, let newName {
            object["name"] = .string(newName)
            // A preset short form ({"name": "Right Edge"}) is a preset because of its name; keep
            // it one under the new name.
            if let preset = zone.builtInPreset { object["builtInPreset"] = .string(preset.rawValue) }
        }
        if let rect { object["rect"] = json(rect) }
        if let color { object["color"] = .string(color.hex) }
        if let index {
            guard JSONValue.object(object) != document.zones[index] else { return document.data }
            try document.replaceZone(at: index, with: .object(object))
        } else {
            try document.appendZone(.object(object))
        }
        if renamed, let newName {
            let newID = object["id"] == nil ? StableID.zone(newName) : zone.id
            try renameReferences(from: zone, to: newName, newID: newID, in: &document)
        }
        return document.data
    }

    /// Puts a preset zone back to its default rectangle ("Reset preset").
    public static func resetPreset(_ zoneID: UUID, in snapshot: EditorSnapshot) throws(Failure) -> Data {
        guard let zone = ZoneLookup.zone(zoneID, in: snapshot.config.zones), let preset = zone.builtInPreset else {
            throw Failure("only preset zones can be reset")
        }
        return try update(zoneID, ZoneChange(rect: preset.rect), in: snapshot)
    }

    /// Deletes zone `zoneID`. Rules that use it move to the whole pad or another zone, or the
    /// delete is refused (``ZoneReassignment/refuse``).
    public static func delete(_ zoneID: UUID, reassign: ZoneReassignment, in snapshot: EditorSnapshot)
        throws(Failure) -> Data
    {
        let config = snapshot.config
        guard let zone = ZoneLookup.zone(zoneID, in: config.zones) else {
            throw Failure("the zone no longer exists (config.json changed)")
        }
        let users = rules(using: zoneID, in: snapshot)
        var target: Zone?
        switch reassign {
        case .refuse:
            if !users.isEmpty {
                let names = users.map { "\"\($0.name)\"" }.joined(separator: ", ")
                throw Failure("\"\(zone.name)\" is used by \(names); choose where those rules go")
            }
        case .wholePad:
            break
        case .zone(let id):
            guard id != zoneID, let other = ZoneLookup.zone(id, in: config.zones) else {
                throw Failure("pick another zone for the rules")
            }
            target = other
        }
        var document = snapshot.document
        if let index = rawIndex(of: zone, in: document) {
            try document.removeZones(at: IndexSet(integer: index))
        }
        let raws = document.rules
        for entry in users {
            guard var rule = raws[safe: entry.index]?.object, let trigger = rule["trigger"]?.object else { continue }
            let declared = target.map { snapshot.declaredZoneIDs.contains($0.id) } ?? false
            rule["trigger"] = .object(reassigned(trigger, to: target, declared: declared))
            try document.replaceRule(at: entry.index, with: .object(rule))
        }
        return document.data
    }

    // MARK: Helpers

    /// `trigger` pointing at `target` (`nil` for the whole pad), by ID when it used an ID and
    /// the target is declared, else by name.
    private static func reassigned(_ trigger: [String: JSONValue], to target: Zone?, declared: Bool)
        -> [String: JSONValue]
    {
        var trigger = trigger
        let byID = trigger["zoneID"] != nil
        trigger.removeValue(forKey: "zone")
        if let target {
            if byID, declared {
                trigger["zoneID"] = .string(target.id.uuidString)
            } else {
                trigger.removeValue(forKey: "zoneID")
                trigger["zone"] = .string(target.name)
            }
        } else if byID {
            trigger["zoneID"] = .null
        }
        return trigger
    }

    /// Rewrites references to `zone` in every rule (valid or not): `"zone"` names that match its
    /// old name, and `"zoneID"`s of its old ID when the ID follows the name.
    private static func renameReferences(
        from zone: Zone, to newName: String, newID: UUID, in document: inout ConfigDocument
    ) throws(Failure) {
        for (index, raw) in document.rules.enumerated() {
            guard var rule = raw.object, var trigger = rule["trigger"]?.object else { continue }
            var changed = false
            if let name = trigger["zone"]?.string, name.lowercased() == zone.name.lowercased() {
                trigger["zone"] = .string(newName)
                changed = true
            }
            if newID != zone.id, let text = trigger["zoneID"]?.string, UUID(uuidString: text) == zone.id {
                trigger["zoneID"] = .string(newID.uuidString)
                changed = true
            }
            guard changed else { continue }
            rule["trigger"] = .object(trigger)
            try document.replaceRule(at: index, with: .object(rule))
        }
    }

    /// The index in `"zones"` of the entry that declares `zone`.
    static func rawIndex(of zone: Zone, in document: ConfigDocument) -> Int? {
        let name = zone.name.lowercased()
        return document.zones.firstIndex { value in
            if let text = value.string { return preset(named: text)?.defaultName.lowercased() == name }
            guard let object = value.object else { return false }
            if object["id"]?.string.flatMap(UUID.init(uuidString:)) == zone.id { return true }
            let declared =
                object["name"]?.string
                ?? object["builtInPreset"]?.string.flatMap { ZonePreset(rawValue: $0)?.defaultName }
            return declared?.lowercased() == name
        }
    }

    /// A zone entry as an object (a preset key such as `"rightEdge"` becomes its object form).
    private static func expanded(_ value: JSONValue) -> [String: JSONValue] {
        if let text = value.string, let preset = preset(named: text) {
            return ["name": .string(preset.defaultName), "builtInPreset": .string(preset.rawValue)]
        }
        return value.object ?? [:]
    }

    /// The entry for a zone the file does not declare yet (a preset rules only name).
    private static func undeclared(_ zone: Zone) -> [String: JSONValue] {
        var object: [String: JSONValue] = ["name": .string(zone.name), "rect": json(zone.rect)]
        object["color"] = .string(zone.color.hex)
        if let preset = zone.builtInPreset { object["builtInPreset"] = .string(preset.rawValue) }
        return object
    }

    /// Whether most declared zone objects carry an `"id"` (the verbose default config).
    private static func usesZoneIDs(_ document: ConfigDocument) -> Bool {
        let objects = document.zones.compactMap(\.object)
        guard !objects.isEmpty else { return false }
        return Double(objects.filter { $0["id"] != nil }.count) > Double(objects.count) / 2
    }

    /// A preset by its key (`rightEdge`) or its default name (`Right Edge`), ignoring case, as
    /// the loader resolves them (docs/06 §8).
    static func preset(named name: String) -> ZonePreset? {
        let lowered = name.lowercased()
        return ZonePreset.allCases.first {
            $0.rawValue.lowercased() == lowered || $0.defaultName.lowercased() == lowered
        }
    }

    static func json(_ rect: NormRect) -> JSONValue {
        .object([
            "x": .number(round(rect.x)), "y": .number(round(rect.y)), "width": .number(round(rect.width)),
            "height": .number(round(rect.height)),
        ])
    }

    /// Rounds to 3 decimals so values stay readable in the file.
    private static func round(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}
