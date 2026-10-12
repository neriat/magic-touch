import ConfigModel
import ConfigStore
import Foundation

/// How a config file refers to things, so GUI writes look like the rest of the file.
public struct DocumentStyle: Sendable, Hashable {
    /// Rules carry explicit `"id"`s (the verbose form the app writes for the default config).
    public var usesRuleIDs: Bool
    /// Triggers use `"zoneID"` rather than `"zone"` names.
    public var usesZoneIDs: Bool
    /// Rules use `"profileID"` rather than `"profile"` names.
    public var usesProfileIDs: Bool

    /// The hand-editable style: names, no IDs.
    public static let names = DocumentStyle(usesRuleIDs: false, usesZoneIDs: false, usesProfileIDs: false)

    /// Creates a style.
    public init(usesRuleIDs: Bool, usesZoneIDs: Bool, usesProfileIDs: Bool) {
        self.usesRuleIDs = usesRuleIDs
        self.usesZoneIDs = usesZoneIDs
        self.usesProfileIDs = usesProfileIDs
    }

    /// The style of `rules` (raw rule objects): IDs only when most rules use them.
    public init(rules: [JSONValue]) {
        let objects = rules.compactMap(\.object)
        guard !objects.isEmpty else {
            self = .names
            return
        }
        let half = Double(objects.count) / 2
        let withIDs = objects.filter { $0["id"] != nil }.count
        let zoneIDs = objects.filter { $0["trigger"]?.object?["zoneID"].map { $0 != .null } ?? false }.count
        let zoneNames = objects.filter { $0["trigger"]?.object?["zone"] != nil }.count
        let profileIDs = objects.filter { $0["profileID"] != nil }.count
        let profileNames = objects.filter { $0["profile"] != nil }.count
        usesRuleIDs = Double(withIDs) > half
        usesZoneIDs = zoneIDs > zoneNames
        usesProfileIDs = profileIDs > profileNames && Double(profileIDs) > half
    }
}

/// Writes a typed ``Rule`` as a raw rule object in the hand-editable form (docs/06 §1.1).
///
/// Given the rule as it is in the file (`raw`) and as it loaded (`loaded`), only the parts that
/// changed are rewritten: unchanged triggers and actions keep their raw JSON (names, `"keys"`,
/// short forms, unknown and unsupported types), absent defaults stay absent, and references stay
/// by name or by ID the way the user wrote them.
public struct RuleWriter: Sendable {
    /// The config the rule belongs to (zones and profiles).
    public var config: MagicTouchConfig
    /// The file's style, for new rules and fields.
    public var style: DocumentStyle
    /// The names of zones declared in the file's `"zones"` array (presets that are only
    /// referenced by name are not declared and are always written by name).
    public var declaredZoneIDs: Set<UUID>

    /// Creates a writer.
    public init(config: MagicTouchConfig, style: DocumentStyle, declaredZoneIDs: Set<UUID>) {
        self.config = config
        self.style = style
        self.declaredZoneIDs = declaredZoneIDs
    }

    // swiftlint:disable cyclomatic_complexity
    /// The raw object for `rule`. `raw` and `loaded` describe the rule before the edit (`nil`
    /// for a new rule).
    public func object(for rule: Rule, raw: JSONValue? = nil, loaded: Rule? = nil) -> JSONValue {
        var members = raw?.object ?? [:]
        let isNew = raw == nil
        func set<T: Equatable>(_ key: String, _ value: T, default fallback: T, _ encode: (T) -> JSONValue) {
            if members[key] != nil || value != fallback {
                members[key] = encode(value)
            }
        }
        if isNew {
            if style.usesRuleIDs { members["id"] = .string(rule.id.uuidString) }
        } else if members["id"] != nil, let loaded, loaded.id != rule.id {
            members["id"] = .string(rule.id.uuidString)
        }
        members["name"] = .string(rule.name)
        set("enabled", rule.enabled, default: true) { .bool($0) }
        set("dryRun", rule.dryRun, default: false) { .bool($0) }
        set("priority", rule.priority, default: 0) { .number(Double($0)) }
        set("cooldownMs", rule.cooldownMs, default: 0) { .number(Double($0)) }

        if isNew || loaded?.profileID != rule.profileID {
            writeProfile(rule.profileID, into: &members)
        }
        if let loaded, loaded.trigger == rule.trigger, members["trigger"] != nil {
            // Unchanged: keep the raw trigger.
        } else {
            members["trigger"] = trigger(rule.trigger, raw: members["trigger"]?.object ?? [:], loaded: loaded?.trigger)
        }
        if let loaded, loaded.action == rule.action, members["action"] != nil {
            // Unchanged: keep the raw action.
        } else {
            members["action"] = Self.action(rule.action)
        }
        if loaded?.feedback != rule.feedback || isNew {
            if let feedback = rule.feedback, feedback != FeedbackOverride() {
                members["feedback"] = Self.encode(feedback)
            } else {
                members.removeValue(forKey: "feedback")
            }
        }
        if loaded?.icon != rule.icon || isNew {
            members["icon"] = rule.icon.map { .string($0) }
            if rule.icon == nil { members.removeValue(forKey: "icon") }
        }
        if loaded?.notes != rule.notes || isNew {
            if let notes = rule.notes, !notes.isEmpty {
                members["notes"] = .string(notes)
            } else {
                members.removeValue(forKey: "notes")
            }
        }
        return .object(members)
    }
    // swiftlint:enable cyclomatic_complexity

    private func writeProfile(_ profileID: UUID, into members: inout [String: JSONValue]) {
        let profile = config.profiles.first { $0.id == profileID }
        let name = profile?.name ?? ConfigLoader.defaultProfileName
        if members["profileID"] != nil || (members["profile"] == nil && style.usesProfileIDs) {
            members["profileID"] = .string(profileID.uuidString)
            members.removeValue(forKey: "profile")
        } else if name == ConfigLoader.defaultProfileName && members["profile"] == nil {
            // Default is implied.
        } else {
            members["profile"] = .string(name)
        }
    }

    private func trigger(_ trigger: Trigger, raw: [String: JSONValue], loaded: Trigger?) -> JSONValue {
        var members = raw
        members["fingers"] = .number(Double(trigger.fingers))
        if loaded?.zoneID != trigger.zoneID || loaded == nil {
            let zone = trigger.zoneID.flatMap { id in config.zones.first { $0.id == id } }
            let byID =
                members["zoneID"] != nil || (members["zone"] == nil && style.usesZoneIDs)
            if let zone {
                if byID && declaredZoneIDs.contains(zone.id) {
                    members["zoneID"] = .string(zone.id.uuidString)
                    members.removeValue(forKey: "zone")
                } else {
                    members["zone"] = .string(zone.name)
                    members.removeValue(forKey: "zoneID")
                }
            } else {
                members.removeValue(forKey: "zone")
                if members["zoneID"] != nil { members["zoneID"] = .null }
            }
        }
        if members["zoneMode"] != nil || trigger.zoneMode != .start {
            members["zoneMode"] = .string(trigger.zoneMode.rawValue)
        }
        if loaded?.gesture != trigger.gesture || members["gesture"] == nil {
            members["gesture"] = Self.gesture(trigger.gesture)
        }
        if loaded?.thresholds != trigger.thresholds || loaded == nil {
            if let thresholds = trigger.thresholds, thresholds != ThresholdOverrides() {
                members["thresholds"] = Self.encode(thresholds)
            } else {
                members.removeValue(forKey: "thresholds")
            }
        }
        if let claimEarly = trigger.claimEarly {
            members["claimEarly"] = .bool(claimEarly)
        } else {
            members.removeValue(forKey: "claimEarly")
        }
        return .object(members)
    }

    /// A gesture in the readable form (defaults left out).
    public static func gesture(_ gesture: Gesture) -> JSONValue {
        guard var members = encode(gesture).object else { return encode(gesture) }
        if members["invert"] == .bool(false) { members.removeValue(forKey: "invert") }
        if members["continuous"] == .bool(false) { members.removeValue(forKey: "continuous") }
        return .object(members)
    }

    /// An action in the readable form: `"keys"` for shortcuts, defaults left out.
    public static func action(_ action: Action) -> JSONValue {
        switch action {
        case .unsupported(let raw):
            return raw
        case .keyShortcut(let keyCode, let modifiers, let display):
            if let keys = KeyShortcutParser.keysString(keyCode: keyCode, modifiers: modifiers) {
                return .object(["type": .string("keyShortcut"), "keys": .string(keys)])
            }
            return .object([
                "type": .string("keyShortcut"), "keyCode": .number(Double(keyCode)),
                "modifiers": .array(modifiers.map { .string($0.rawValue) }), "display": .string(display),
            ])
        case .stepped(let increase, let decrease):
            return .object([
                "type": .string("stepped"), "increase": Self.action(increase), "decrease": Self.action(decrease),
            ])
        case .sequence(let steps, let delayMs):
            var members: [String: JSONValue] = ["type": .string("sequence"), "steps": .array(steps.map(Self.action))]
            if delayMs != 50 { members["delayMs"] = .number(Double(delayMs)) }
            return .object(members)
        default:
            guard var members = encode(action).object else { return encode(action) }
            let defaults: [String: JSONValue] = [
                "count": .number(1), "modifiers": .array([]), "fine": .bool(false), "invert": .bool(false),
                "toggle": .bool(false), "shell": .string("/bin/zsh"), "timeoutSec": .number(10),
            ]
            for (key, value) in defaults where members[key] == value { members.removeValue(forKey: key) }
            return .object(members)
        }
    }

    static func encode<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? JSONEncoder().encode(value),
            let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return .null }
        return decoded
    }
}

extension JSONValue {
    /// The members of an object, or `nil`.
    var object: [String: JSONValue]? {
        if case .object(let members) = self { return members }
        return nil
    }

    /// The string, or `nil`.
    var string: String? {
        if case .string(let string) = self { return string }
        return nil
    }
}
