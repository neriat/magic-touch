import ConfigModel
import Foundation

/// A config file after loading: the runnable config plus every issue found (docs/06 §1.1, §3).
public struct LoadedConfig: Sendable {
    /// The runnable config. Rules with errors are left out (they stay in the file).
    public var config: MagicTouchConfig
    /// Every error and warning, in file order.
    public var issues: [ConfigIssue]
    /// The number of rules in the file, including the ones with errors.
    public var totalRules: Int
    /// The rules that were left out because of errors: path, name and the first error.
    public var skippedRules: [SkippedRule]
    /// The file's `schemaVersion` before migration.
    public var fileSchemaVersion: Int
    /// Whether migrations ran (the caller backs up and saves ``migratedJSON``).
    public var migrated: Bool
    /// The migrated file contents, when ``migrated`` is true.
    public var migratedJSON: JSONValue?
    /// The JSON path of each loaded rule, such as `rules[2]`, by rule ID.
    public var rulePaths: [UUID: String] = [:]

    /// The errors.
    public var errors: [ConfigIssue] { issues.filter { $0.severity == .error } }
    /// The warnings.
    public var warnings: [ConfigIssue] { issues.filter { $0.severity == .warning } }
}

/// A rule that the loader left out.
public struct SkippedRule: Sendable, Hashable {
    /// The JSON path, such as `rules[3]`.
    public var path: String
    /// The rule's name (or the path when it has none).
    public var name: String
    /// The first error.
    public var message: String
}

/// What the validator may ask the system about. Every check is optional.
public struct ValidationEnvironment: Sendable {
    /// Whether an app with this bundle ID is installed. `nil` skips the check.
    public var appExists: (@Sendable (String) -> Bool)?

    /// Creates an environment.
    public init(appExists: (@Sendable (String) -> Bool)? = nil) {
        self.appExists = appExists
    }
}

/// Reads the hand-editable config format (docs/06 §1.1) into a ``MagicTouchConfig``.
///
/// - IDs are optional; missing ones are derived from names (``StableID``).
/// - `"zone"` and `"profile"` refer to zones and profiles by name; zones may also name a preset
///   by its key or name (`"rightEdge"`, `"Right Edge"`), which adds the preset zone implicitly.
/// - `"keys": "cmd+shift+t"` is parsed into `keyCode`, `modifiers` and `display`.
/// - Common fields may be omitted and take their defaults.
///
/// A broken rule does not break the file: it is reported and left out, and the others load.
/// Only unreadable JSON, a wrong top-level shape or a newer schema fail the whole file.
public enum ConfigLoader {
    /// The name of the profile every rule falls back to.
    public static let defaultProfileName = "Default"

    /// Loads config data.
    public static func load(data: Data, environment: ValidationEnvironment = ValidationEnvironment())
        throws(ConfigLoadError) -> LoadedConfig
    {
        try load(json: try JSONValue.parse(data), environment: environment)
    }

    /// Loads a parsed config.
    public static func load(json: JSONValue, environment: ValidationEnvironment = ValidationEnvironment())
        throws(ConfigLoadError) -> LoadedConfig
    {
        guard var root = json.objectValue else {
            throw .structure("the top level must be a JSON object, not \(json.jsonTypeName)")
        }
        var issues: [ConfigIssue] = []

        // Version and migration (docs/06 §4).
        var fileVersion = MagicTouchConfig.currentSchemaVersion
        if let version = root["schemaVersion"] {
            guard let number = version.intValue else { throw .structure("schemaVersion must be a whole number") }
            fileVersion = number
        } else {
            issues.append(.warning("schemaVersion", "missing; assuming \(MagicTouchConfig.currentSchemaVersion)"))
        }
        if fileVersion > MagicTouchConfig.currentSchemaVersion {
            throw .newerSchema(found: fileVersion, supported: MagicTouchConfig.currentSchemaVersion)
        }
        let migrated = fileVersion < MagicTouchConfig.currentSchemaVersion
        if migrated {
            do {
                try ConfigMigrator.migrate(&root, from: fileVersion)
            } catch {
                throw .structure("migration from schemaVersion \(fileVersion) failed: \(error)")
            }
        }

        let known: Set = ["$schema", "schemaVersion", "settings", "zones", "profiles", "rules"]
        for key in root.keys.sorted() where !known.contains(key) {
            issues.append(.warning(key, "unknown top-level key (ignored)"))
        }

        var normalizer = ConfigNormalizer(environment: environment)
        let settings = normalizer.settings(root["settings"])
        try normalizer.zones(root["zones"])
        try normalizer.profiles(root["profiles"])
        let rules = try normalizer.rules(root["rules"])
        issues += normalizer.issues

        let config = MagicTouchConfig(
            schemaVersion: MagicTouchConfig.currentSchemaVersion, settings: settings, zones: normalizer.zoneList,
            profiles: normalizer.profileList, rules: rules)
        return LoadedConfig(
            config: config, issues: issues, totalRules: normalizer.totalRules, skippedRules: normalizer.skipped,
            fileSchemaVersion: fileVersion, migrated: migrated, migratedJSON: migrated ? .object(root) : nil,
            rulePaths: normalizer.rulePaths)
    }
}

/// Resolves names, fills defaults and decodes each section, collecting issues.
struct ConfigNormalizer {
    let environment: ValidationEnvironment
    var issues: [ConfigIssue] = []
    var zoneList: [Zone] = []
    var profileList: [Profile] = []
    var skipped: [SkippedRule] = []
    var totalRules = 0
    var rulePaths: [UUID: String] = [:]

    init(environment: ValidationEnvironment) {
        self.environment = environment
    }

    // MARK: Settings

    mutating func settings(_ value: JSONValue?) -> Settings {
        guard let value, value != .null else { return Settings() }
        guard let members = value.objectValue else {
            issues.append(.error("settings", "should be an object; using the defaults"))
            return Settings()
        }
        let known: Set = [
            "thresholds", "launchAtLogin", "showMenuBarIcon", "showDockIcon", "hud", "haptics", "sound",
            "palmRejection", "ignoreAfterTypingMs", "disabledDeviceIDs", "globalDryRun", "pauseShortcutName",
            "logLevel",
        ]
        for key in members.keys.sorted() where !known.contains(key) {
            issues.append(.warning("settings", field: key, "unknown setting (ignored)"))
        }
        do {
            return try value.decode(Settings.self)
        } catch {
            let (field, message) = DecodingErrorFormatter.describe(error)
            issues.append(.error("settings", field: field, "\(message); using the default settings"))
            return Settings()
        }
    }

    // MARK: Zones

    mutating func zones(_ value: JSONValue?) throws(ConfigLoadError) {
        guard let value, value != .null else { return }
        guard let elements = value.arrayValue else { throw .structure("zones must be an array") }
        for (index, element) in elements.enumerated() {
            let path = "zones[\(index)]"
            guard let zone = zone(element, path: path) else { continue }
            if zoneList.contains(where: { $0.name.lowercased() == zone.name.lowercased() }) {
                issues.append(.error(path, "duplicate zone name \"\(zone.name)\""))
                continue
            }
            if zoneList.contains(where: { $0.id == zone.id }) {
                issues.append(.error(path, "duplicate zone id \(zone.id.uuidString)"))
                continue
            }
            zoneList.append(zone)
        }
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    mutating func zone(_ element: JSONValue, path: String) -> Zone? {
        if let reference = element.stringValue {
            guard let preset = Self.preset(named: reference) else {
                issues.append(.error(path, "\"\(reference)\" is not a zone preset"))
                return nil
            }
            return Zone.preset(preset, id: StableID.zone(preset.defaultName))
        }
        guard var members = element.objectValue else {
            issues.append(.error(path, "a zone should be an object or a preset name"))
            return nil
        }
        var preset: ZonePreset?
        if let presetName = members["builtInPreset"]?.stringValue {
            preset = ZonePreset(rawValue: presetName)
            if preset == nil {
                issues.append(.error(path, field: "builtInPreset", "\"\(presetName)\" is not a zone preset"))
                return nil
            }
        } else if let name = members["name"]?.stringValue, members["rect"] == nil {
            preset = Self.preset(named: name)
        }
        if members["name"] == nil, let preset { members["name"] = .string(preset.defaultName) }
        guard let name = members["name"]?.stringValue, !name.isEmpty else {
            issues.append(.error(path, field: "name", "is missing"))
            return nil
        }
        if members["rect"] == nil, let preset {
            members["rect"] = .object([
                "x": .number(preset.rect.x), "y": .number(preset.rect.y), "width": .number(preset.rect.width),
                "height": .number(preset.rect.height),
            ])
        }
        if members["color"] == nil { members["color"] = .string(preset?.defaultColor.hex ?? "#8E8E93") }
        if !assignID(&members, path: path, fallback: StableID.zone(name)) { return nil }
        for key in members.keys.sorted() where !["id", "name", "rect", "color", "builtInPreset"].contains(key) {
            issues.append(.warning(path, field: key, "unknown key (ignored)"))
        }
        do {
            let zone = try JSONValue.object(members).decode(Zone.self)
            let rect = zone.rect
            let inside = rect.x >= 0 && rect.y >= 0 && rect.maxX <= 1.000_001 && rect.maxY <= 1.000_001
            guard inside, rect.width >= 0.05, rect.height >= 0.05 else {
                issues.append(
                    .error(path, field: "rect", "must lie within 0…1 and be at least 0.05 × 0.05 (zone \"\(name)\")"))
                return nil
            }
            return zone
        } catch {
            let (field, message) = DecodingErrorFormatter.describe(error)
            issues.append(.error(path, field: field, message))
            return nil
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    /// A preset by its key (`rightEdge`) or its default name (`Right Edge`), ignoring case.
    static func preset(named name: String) -> ZonePreset? {
        let lowered = name.lowercased()
        return ZonePreset.allCases.first {
            $0.rawValue.lowercased() == lowered || $0.defaultName.lowercased() == lowered
        }
    }

    // MARK: Profiles

    // swiftlint:disable cyclomatic_complexity
    mutating func profiles(_ value: JSONValue?) throws(ConfigLoadError) {
        if let value, value != .null {
            guard let elements = value.arrayValue else { throw .structure("profiles must be an array") }
            for (index, element) in elements.enumerated() {
                let path = "profiles[\(index)]"
                guard var members = element.objectValue else {
                    issues.append(.error(path, "a profile should be an object"))
                    continue
                }
                guard let name = members["name"]?.stringValue, !name.isEmpty else {
                    issues.append(.error(path, field: "name", "is missing"))
                    continue
                }
                if members["enabled"] == nil { members["enabled"] = .bool(true) }
                if members["scope"] == nil { members["scope"] = .object(["type": .string("global")]) }
                guard assignID(&members, path: path, fallback: StableID.profile(name)) else { continue }
                do {
                    let profile = try JSONValue.object(members).decode(Profile.self)
                    if profileList.contains(where: { $0.name.lowercased() == name.lowercased() || $0.id == profile.id })
                    {
                        issues.append(.error(path, "duplicate profile \"\(name)\""))
                        continue
                    }
                    profileList.append(profile)
                } catch {
                    let (field, message) = DecodingErrorFormatter.describe(error)
                    issues.append(.error(path, field: field, message))
                }
            }
        }
        if !profileList.contains(where: { $0.name == ConfigLoader.defaultProfileName }) {
            profileList.insert(
                Profile(id: StableID.profile(ConfigLoader.defaultProfileName), name: ConfigLoader.defaultProfileName),
                at: 0)
        }
    }
    // swiftlint:enable cyclomatic_complexity

    var defaultProfileID: UUID {
        profileList.first { $0.name == ConfigLoader.defaultProfileName }?.id
            ?? StableID.profile(ConfigLoader.defaultProfileName)
    }
}
