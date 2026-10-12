import ConfigModel
import ConfigStore
import Foundation

/// One row of the rules list: a rule that loaded, or one the loader left out because of an
/// error (it stays in the file and is shown with an "invalid" badge).
public struct RuleEntry: Identifiable, Hashable, Sendable {
    /// A row's identity.
    public enum ID: Hashable, Sendable {
        /// A rule that loaded, by its ID.
        case rule(UUID)
        /// A rule that did not load, by its position in the file.
        case invalid(Int)
    }

    /// The row's identity.
    public var id: ID
    /// The position in the file's `"rules"` array.
    public var index: Int
    /// The rule, or `nil` when it did not load.
    public var rule: Rule?
    /// The rule's name.
    public var name: String
    /// The profile the rule belongs to.
    public var profileID: UUID
    /// Why the rule did not load.
    public var error: String?

    /// The rule's ID, when it loaded.
    public var ruleID: UUID? { rule?.id }
}

/// `config.json` as the editor sees it: the text, the loaded config and the rows.
public struct EditorSnapshot: Sendable {
    /// The file contents.
    public let data: Data
    /// The editable text.
    public let document: ConfigDocument
    /// The loaded config with its issues.
    public let loaded: LoadedConfig
    /// Every rule in file order, including invalid ones.
    public let entries: [RuleEntry]
    /// How the file refers to zones, profiles and IDs.
    public let style: DocumentStyle
    /// The zones declared in the file's `"zones"` array.
    public let declaredZoneIDs: Set<UUID>

    /// The runnable config.
    public var config: MagicTouchConfig { loaded.config }

    /// Reads `data`. Fails when the file cannot be used at all (not JSON, wrong shape, newer
    /// schema); rule errors are fine and show up as invalid entries.
    public init(data: Data, environment: ValidationEnvironment = ValidationEnvironment())
        throws(ConfigDocument.EditError)
    {
        self.data = data
        document = try ConfigDocument(data: data)
        do {
            loaded = try ConfigLoader.load(data: data, environment: environment)
        } catch {
            throw ConfigDocument.EditError(error.description)
        }
        let raw = document.rules
        style = DocumentStyle(rules: raw)
        let config = loaded.config
        var byPath: [String: Rule] = [:]
        for rule in config.rules {
            if let path = loaded.rulePaths[rule.id] { byPath[path] = rule }
        }
        let skipped = Dictionary(loaded.skippedRules.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let defaultProfile =
            config.profiles.first { $0.name == ConfigLoader.defaultProfileName }?.id
            ?? StableID.profile(ConfigLoader.defaultProfileName)
        entries = raw.indices.map { index in
            let path = "rules[\(index)]"
            if let rule = byPath[path] {
                return RuleEntry(
                    id: .rule(rule.id), index: index, rule: rule, name: rule.name, profileID: rule.profileID)
            }
            let object = raw[index].object
            let name = object?["name"]?.string ?? skipped[path]?.name ?? path
            var profileID = defaultProfile
            if let profileName = object?["profile"]?.string,
                let profile = config.profiles.first(where: { $0.name.lowercased() == profileName.lowercased() })
            {
                profileID = profile.id
            } else if let text = object?["profileID"]?.string, let id = UUID(uuidString: text),
                config.profiles.contains(where: { $0.id == id })
            {
                profileID = id
            }
            return RuleEntry(
                id: .invalid(index), index: index, rule: nil, name: name, profileID: profileID,
                error: skipped[path]?.message ?? "invalid")
        }
        let zoneObjects = document.zones
        declaredZoneIDs = Set(
            config.zones.filter { zone in
                zoneObjects.contains { value in
                    let name = value.object?["name"]?.string ?? value.string
                    return name?.lowercased() == zone.name.lowercased()
                        || value.object?["id"]?.string == zone.id.uuidString
                }
            }.map(\.id))
    }

    /// The entry for a loaded rule.
    public func entry(for ruleID: UUID) -> RuleEntry? {
        entries.first { $0.ruleID == ruleID }
    }

    /// A writer for this file.
    public var writer: RuleWriter {
        RuleWriter(config: config, style: style, declaredZoneIDs: declaredZoneIDs)
    }

    /// The issues of the rule at `index` (errors and warnings, not conflicts).
    public func issues(forRuleAt index: Int) -> [ConfigIssue] {
        loaded.issues.filter { $0.path == "rules[\(index)]" }
    }

    /// A rule name not used yet: `base`, or `base 2`, `base 3`, …
    public func uniqueName(_ base: String, excluding index: Int? = nil) -> String {
        let taken = Set(entries.filter { $0.index != index }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }
}
