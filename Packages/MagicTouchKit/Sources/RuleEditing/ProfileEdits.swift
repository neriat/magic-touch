import ConfigModel
import ConfigStore
import Foundation

/// A change to a profile: each field that is not `nil` is set.
public struct ProfileChange: Sendable, Hashable {
    /// The new name. Rules that refer to the profile follow it.
    public var name: String?
    /// Turns the profile on or off.
    public var enabled: Bool?
    /// The new scope.
    public var scope: Profile.Scope?

    /// Creates a change.
    public init(name: String? = nil, enabled: Bool? = nil, scope: Profile.Scope? = nil) {
        self.name = name
        self.enabled = enabled
        self.scope = scope
    }
}

/// What happens to a profile's rules when it is deleted (docs/07 §5).
public enum ProfileReassignment: Sendable, Hashable {
    /// Refuse to delete a profile that has rules.
    case refuse
    /// The rules move to another profile (Default included).
    case profile(UUID)
    /// The rules are deleted with the profile.
    case deleteRules
}

/// The edits of the Profiles screen (docs/07 §5) as pure functions from a snapshot to new file
/// data. They change only the profile's own entry in `"profiles"` and, for a rename or delete,
/// the rules that refer to it (docs/06 §1.2).
public enum ProfileEdits {
    /// Why an edit cannot be made.
    public typealias Failure = ConfigDocument.EditError

    // MARK: Queries

    /// The rows (valid or not) that belong to profile `profileID`.
    public static func rules(in profileID: UUID, snapshot: EditorSnapshot) -> [RuleEntry] {
        snapshot.entries.filter { $0.profileID == profileID }
    }

    /// Whether `profile` is the Default profile, which every rule without a profile uses.
    public static func isDefault(_ profile: Profile) -> Bool {
        profile.name == ConfigLoader.defaultProfileName
    }

    /// A name for a new profile: "Profile 1", "Profile 2", …
    public static func newProfileName(in config: MagicTouchConfig) -> String {
        let taken = Set(config.profiles.map { $0.name.lowercased() })
        var number = 1
        while taken.contains("profile \(number)") { number += 1 }
        return "Profile \(number)"
    }

    /// `name` trimmed, or an error when it is empty or another profile's name.
    public static func validatedName(_ name: String, for profile: Profile?, in config: MagicTouchConfig)
        throws(Failure) -> String
    {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure("a profile needs a name") }
        if config.profiles.contains(where: { $0.id != profile?.id && $0.name.lowercased() == trimmed.lowercased() }) {
            throw Failure("another profile is already named \"\(trimmed)\"")
        }
        if let profile, isDefault(profile), trimmed != profile.name {
            throw Failure("\"Default\" can't be renamed: rules without a profile belong to it")
        }
        return trimmed
    }

    // MARK: Edits

    // swiftlint:disable cyclomatic_complexity

    /// Adds a profile (named "Profile N" unless `name` is given). Returns the file and the name.
    public static func create(name: String? = nil, scope: Profile.Scope, in snapshot: EditorSnapshot)
        throws(Failure) -> (data: Data, name: String)
    {
        let config = snapshot.config
        let name = try validatedName(name ?? newProfileName(in: config), for: nil, in: config)
        var object: [String: JSONValue] = [:]
        if usesProfileIDs(snapshot.document) { object["id"] = .string(UUID().uuidString) }
        object["name"] = .string(name)
        object["scope"] = json(scope, raw: nil)
        var document = snapshot.document
        try document.appendProfile(.object(object))
        return (document.data, name)
    }

    /// Changes profile `profileID`. Renaming rewrites the rules that refer to it by its old name
    /// (or by its name-derived ID). The implicit Default profile is declared the first time it is
    /// changed.
    public static func update(_ profileID: UUID, _ change: ProfileChange, in snapshot: EditorSnapshot)
        throws(Failure) -> Data
    {
        let config = snapshot.config
        guard let profile = config.profiles.first(where: { $0.id == profileID }) else {
            throw Failure("the profile no longer exists (config.json changed)")
        }
        let newName = try change.name.map { name throws(Failure) in try validatedName(name, for: profile, in: config) }
        let renamed = newName.map { $0 != profile.name } ?? false
        var document = snapshot.document
        let index = rawIndex(of: profile, in: document)
        var object = index.flatMap { document.profiles[$0].object } ?? ["name": .string(profile.name)]
        if renamed, let newName { object["name"] = .string(newName) }
        if let enabled = change.enabled {
            if enabled && object["enabled"] == nil {
                // On is the default; nothing to write.
            } else {
                object["enabled"] = .bool(enabled)
            }
        }
        if let scope = change.scope, scope != profile.scope {
            object["scope"] = json(scope, raw: object["scope"]?.object)
        }
        if let index {
            guard JSONValue.object(object) != document.profiles[index] else { return document.data }
            try document.replaceProfile(at: index, with: .object(object))
        } else {
            guard object != ["name": .string(profile.name)] else { return document.data }
            try document.appendProfile(.object(object))
        }
        if renamed, let newName {
            let newID = object["id"] == nil ? StableID.profile(newName) : profile.id
            try rewriteReferences(to: profile, in: &document) { rule in
                if rule["profile"] != nil { rule["profile"] = .string(newName) }
                if rule["profileID"] != nil { rule["profileID"] = .string(newID.uuidString) }
            }
        }
        return document.data
    }

    /// Deletes profile `profileID`. Its rules move to another profile, are deleted with it, or the
    /// delete is refused (``ProfileReassignment/refuse``). Default can't be deleted.
    public static func delete(_ profileID: UUID, reassign: ProfileReassignment, in snapshot: EditorSnapshot)
        throws(Failure) -> Data
    {
        let config = snapshot.config
        guard let profile = config.profiles.first(where: { $0.id == profileID }) else {
            throw Failure("the profile no longer exists (config.json changed)")
        }
        guard !isDefault(profile) else { throw Failure("\"Default\" can't be deleted") }
        let members = rules(in: profileID, snapshot: snapshot)
        var target: Profile?
        switch reassign {
        case .refuse:
            if !members.isEmpty {
                throw Failure("\"\(profile.name)\" has \(members.count) rule(s); choose where they go")
            }
        case .profile(let id):
            guard id != profileID, let other = config.profiles.first(where: { $0.id == id }) else {
                throw Failure("pick another profile for the rules")
            }
            target = other
        case .deleteRules:
            break
        }
        var document = snapshot.document
        if let index = rawIndex(of: profile, in: document) {
            try document.removeProfiles(at: IndexSet(integer: index))
        }
        if case .deleteRules = reassign {
            try document.removeRules(at: IndexSet(members.map(\.index)))
        } else if let target {
            let byIDTarget = target.id.uuidString
            try rewriteReferences(to: profile, extra: Set(members.map(\.index)), in: &document) { rule in
                let byID = rule["profileID"] != nil
                rule.removeValue(forKey: "profile")
                rule.removeValue(forKey: "profileID")
                if byID {
                    rule["profileID"] = .string(byIDTarget)
                } else if !isDefault(target) {
                    rule["profile"] = .string(target.name)
                }
            }
        }
        return document.data
    }

    // swiftlint:enable cyclomatic_complexity

    // MARK: Helpers

    /// Applies `edit` to every rule object that refers to `profile` (by name or ID), plus the
    /// rules at `extra` (rules that belong to it without naming it).
    private static func rewriteReferences(
        to profile: Profile, extra: Set<Int> = [], in document: inout ConfigDocument,
        _ edit: (inout [String: JSONValue]) -> Void
    ) throws(Failure) {
        for (index, raw) in document.rules.enumerated() {
            guard var rule = raw.object else { continue }
            let byName = rule["profile"]?.string.map { $0.lowercased() == profile.name.lowercased() } ?? false
            let byID = rule["profileID"]?.string.flatMap(UUID.init(uuidString:)) == profile.id
            guard byName || byID || extra.contains(index) else { continue }
            let before = rule
            edit(&rule)
            guard rule != before else { continue }
            try document.replaceRule(at: index, with: .object(rule))
        }
    }

    /// The index in `"profiles"` of the entry that declares `profile`.
    static func rawIndex(of profile: Profile, in document: ConfigDocument) -> Int? {
        document.profiles.firstIndex { value in
            guard let object = value.object else { return false }
            if object["id"]?.string.flatMap(UUID.init(uuidString:)) == profile.id { return true }
            return object["name"]?.string?.lowercased() == profile.name.lowercased()
        }
    }

    /// `scope` as JSON, keeping the keys of `raw` (a global scope without exclusions is
    /// `{"type": "global"}` unless the file wrote `"exclude"`).
    static func json(_ scope: Profile.Scope, raw: [String: JSONValue]?) -> JSONValue {
        let strings = { (apps: [String]) in JSONValue.array(apps.map { .string($0) }) }
        switch scope {
        case .global(let exclude):
            var object: [String: JSONValue] = ["type": .string("global")]
            if !exclude.isEmpty || raw?["exclude"] != nil { object["exclude"] = strings(exclude) }
            return .object(object)
        case .apps(let include):
            return .object(["type": .string("apps"), "include": strings(include)])
        case .disableIn(let apps):
            return .object(["type": .string("disableIn"), "apps": strings(apps)])
        }
    }

    /// Whether most declared profile objects carry an `"id"` (the verbose default config).
    private static func usesProfileIDs(_ document: ConfigDocument) -> Bool {
        let objects = document.profiles.compactMap(\.object)
        guard !objects.isEmpty else { return false }
        return Double(objects.filter { $0["id"] != nil }.count) > Double(objects.count) / 2
    }
}
