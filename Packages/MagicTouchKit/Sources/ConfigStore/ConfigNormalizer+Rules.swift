import ConfigModel
import Foundation

extension ConfigNormalizer {
    // MARK: Rules

    mutating func rules(_ value: JSONValue?) throws(ConfigLoadError) -> [Rule] {
        guard let value, value != .null else { return [] }
        guard let elements = value.arrayValue else { throw .structure("rules must be an array") }
        totalRules = elements.count
        var rules: [Rule] = []
        var names: Set<String> = []
        var ids: Set<UUID> = []
        for (index, element) in elements.enumerated() {
            let path = "rules[\(index)]"
            let before = issues.count
            let rule = rule(element, path: path)
            var ruleErrors = issues[before...].filter { $0.severity == .error }
            if let rule {
                let validation = ConfigValidator.validate(
                    rule: rule, path: path, zones: zoneList, environment: environment)
                issues += validation
                ruleErrors += validation.filter { $0.severity == .error }
                if names.contains(rule.name.lowercased()) {
                    let issue = ConfigIssue.error(path, rule: rule.name, "duplicate rule name")
                    issues.append(issue)
                    ruleErrors.append(issue)
                } else if ids.contains(rule.id) {
                    let issue = ConfigIssue.error(path, rule: rule.name, field: "id", "duplicate rule id")
                    issues.append(issue)
                    ruleErrors.append(issue)
                }
            }
            if let rule, ruleErrors.isEmpty {
                names.insert(rule.name.lowercased())
                ids.insert(rule.id)
                rulePaths[rule.id] = path
                rules.append(rule)
            } else {
                let name = rule?.name ?? element.objectValue?["name"]?.stringValue ?? path
                skipped.append(SkippedRule(path: path, name: name, message: ruleErrors.first?.message ?? "invalid"))
            }
        }
        return rules
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    mutating func rule(_ element: JSONValue, path: String) -> Rule? {
        guard var members = element.objectValue else {
            issues.append(.error(path, "a rule should be an object"))
            return nil
        }
        guard let name = members["name"]?.stringValue, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            issues.append(.error(path, field: "name", "is missing"))
            return nil
        }
        let known: Set = [
            "id", "name", "enabled", "dryRun", "profile", "profileID", "priority", "trigger", "action", "feedback",
            "cooldownMs", "icon", "notes",
        ]
        for key in members.keys.sorted() where !known.contains(key) {
            issues.append(.warning(path, rule: name, field: key, "unknown key (ignored)"))
            members.removeValue(forKey: key)
        }
        guard assignID(&members, path: path, rule: name, fallback: StableID.rule(name)) else { return nil }
        if members["enabled"] == nil { members["enabled"] = .bool(true) }
        if members["dryRun"] == nil { members["dryRun"] = .bool(false) }
        if members["priority"] == nil { members["priority"] = .number(0) }
        if members["cooldownMs"] == nil { members["cooldownMs"] = .number(0) }

        // Profile by name or ID.
        if let profileName = members.removeValue(forKey: "profile") {
            guard let text = profileName.stringValue else {
                issues.append(.error(path, rule: name, field: "profile", "should be a profile name"))
                return nil
            }
            if let profile = profileList.first(where: { $0.name.lowercased() == text.lowercased() }) {
                members["profileID"] = .string(profile.id.uuidString)
            } else {
                issues.append(
                    .warning(path, rule: name, field: "profile", "no profile named \"\(text)\"; using \"Default\""))
                members["profileID"] = .string(defaultProfileID.uuidString)
            }
        } else if let profileID = members["profileID"]?.stringValue {
            if let id = UUID(uuidString: profileID), profileList.contains(where: { $0.id == id }) {
                // Keep it.
            } else {
                issues.append(.warning(path, rule: name, field: "profileID", "profile not found; using \"Default\""))
                members["profileID"] = .string(defaultProfileID.uuidString)
            }
        } else {
            members["profileID"] = .string(defaultProfileID.uuidString)
        }

        // Trigger.
        guard var trigger = members["trigger"]?.objectValue else {
            issues.append(.error(path, rule: name, field: "trigger", "is missing or not an object"))
            return nil
        }
        guard normalizeTrigger(&trigger, path: path, rule: name) else { return nil }
        members["trigger"] = .object(trigger)

        // Action.
        guard let action = members["action"] else {
            issues.append(.error(path, rule: name, field: "action", "is missing"))
            return nil
        }
        guard let normalized = normalizeAction(action, path: path, rule: name, field: "action") else { return nil }
        members["action"] = normalized

        do {
            return try JSONValue.object(members).decode(Rule.self)
        } catch {
            let (field, message) = DecodingErrorFormatter.describe(error)
            issues.append(.error(path, rule: name, field: field, message))
            return nil
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    mutating func normalizeTrigger(_ trigger: inout [String: JSONValue], path: String, rule: String) -> Bool {
        let known: Set = ["fingers", "zone", "zoneID", "zoneMode", "gesture", "thresholds", "claimEarly"]
        for key in trigger.keys.sorted() where !known.contains(key) {
            issues.append(.warning(path, rule: rule, field: "trigger.\(key)", "unknown key (ignored)"))
            trigger.removeValue(forKey: key)
        }
        if let zone = trigger.removeValue(forKey: "zone"), zone != .null {
            guard let name = zone.stringValue else {
                issues.append(.error(path, rule: rule, field: "trigger.zone", "should be a zone name"))
                return false
            }
            if name.lowercased() == "whole pad" || name.lowercased() == "wholepad" {
                trigger["zoneID"] = .null
            } else if let found = zoneList.first(where: { $0.name.lowercased() == name.lowercased() }) {
                trigger["zoneID"] = .string(found.id.uuidString)
            } else if let preset = Self.preset(named: name) {
                let zone = zoneList.first { $0.builtInPreset == preset } ?? addPresetZone(preset)
                trigger["zoneID"] = .string(zone.id.uuidString)
            } else {
                let names = zoneList.map { "\"\($0.name)\"" } + ["a preset such as \"Bottom Edge\" or \"topLeft\""]
                issues.append(
                    .error(
                        path, rule: rule, field: "trigger.zone",
                        "no zone named \"\(name)\" (use \(names.joined(separator: ", ")))"))
                return false
            }
        } else if let zoneID = trigger["zoneID"], zoneID != .null {
            guard let text = zoneID.stringValue, let id = UUID(uuidString: text) else {
                issues.append(.error(path, rule: rule, field: "trigger.zoneID", "should be a UUID"))
                return false
            }
            guard zoneList.contains(where: { $0.id == id }) else {
                issues.append(.error(path, rule: rule, field: "trigger.zoneID", "zone \(text) does not exist"))
                return false
            }
        }
        if let gesture = trigger["gesture"], let type = gesture.stringValue {
            trigger["gesture"] = .object(["type": .string(type)])
        }
        return true
    }

    mutating func addPresetZone(_ preset: ZonePreset) -> Zone {
        let zone = Zone.preset(preset, id: StableID.zone(preset.defaultName))
        zoneList.append(zone)
        return zone
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Fills action defaults and parses `"keys"`, recursively for sequences and stepped actions.
    mutating func normalizeAction(_ action: JSONValue, path: String, rule: String, field: String) -> JSONValue? {
        if let type = action.stringValue { return .object(["type": .string(type)]) }
        guard var members = action.objectValue else {
            issues.append(.error(path, rule: rule, field: field, "should be an object with a \"type\""))
            return nil
        }
        switch members["type"]?.stringValue {
        case "keyShortcut":
            if let keys = members.removeValue(forKey: "keys") {
                guard let text = keys.stringValue else {
                    issues.append(
                        .error(path, rule: rule, field: "\(field).keys", "should be a string such as \"cmd+w\""))
                    return nil
                }
                do {
                    let shortcut = try KeyShortcutParser.parse(text)
                    members["keyCode"] = .number(Double(shortcut.keyCode))
                    if members["modifiers"] == nil {
                        members["modifiers"] = .array(shortcut.modifiers.map { .string($0.rawValue) })
                    }
                    if members["display"] == nil { members["display"] = .string(shortcut.display) }
                } catch {
                    issues.append(.error(path, rule: rule, field: "\(field).keys", error.description))
                    return nil
                }
            } else if members["keyCode"] == nil {
                issues.append(.error(path, rule: rule, field: "\(field).keys", "is missing (for example \"cmd+w\")"))
                return nil
            }
        case "sequence":
            if let steps = members["steps"]?.arrayValue {
                var normalized: [JSONValue] = []
                for (index, step) in steps.enumerated() {
                    guard let value = normalizeAction(step, path: path, rule: rule, field: "\(field).steps[\(index)]")
                    else { return nil }
                    normalized.append(value)
                }
                members["steps"] = .array(normalized)
            }
        case "stepped":
            for key in ["increase", "decrease"] {
                if let step = members[key] {
                    guard let value = normalizeAction(step, path: path, rule: rule, field: "\(field).\(key)") else {
                        return nil
                    }
                    members[key] = value
                }
            }
        default:
            break
        }
        return .object(members)
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    /// Validates or assigns the `id` member. Returns `false` (with an issue) when it is invalid.
    mutating func assignID(
        _ members: inout [String: JSONValue], path: String, rule: String? = nil, fallback: UUID
    ) -> Bool {
        guard let id = members["id"], id != .null else {
            members["id"] = .string(fallback.uuidString)
            return true
        }
        guard let text = id.stringValue, UUID(uuidString: text) != nil else {
            issues.append(.error(path, rule: rule, field: "id", "should be a UUID (or leave it out)"))
            return false
        }
        return true
    }
}
