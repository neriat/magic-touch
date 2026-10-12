import Foundation
import Testing

@testable import ConfigStore

/// The repository root, found from this file's path.
private let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// A minimal JSON Schema (draft 2020-12) validator for the keywords the config schema uses.
private struct MiniSchema {
    let root: [String: Any]

    // swiftlint:disable cyclomatic_complexity function_body_length
    func errors(_ value: Any, _ schema: [String: Any], path: String = "$") -> [String] {
        if let reference = schema["$ref"] as? String {
            let name = reference.replacingOccurrences(of: "#/$defs/", with: "")
            guard let defs = root["$defs"] as? [String: Any], let target = defs[name] as? [String: Any] else {
                return ["\(path): unresolved \(reference)"]
            }
            return errors(value, target, path: path)
        }
        var found: [String] = []
        if let constant = schema["const"], !equal(constant, value) { found.append("\(path): not \(constant)") }
        if let options = schema["enum"] as? [Any], !options.contains(where: { equal($0, value) }) {
            found.append("\(path): \(value) not in enum")
        }
        if let type = schema["type"] {
            let types = (type as? [String]) ?? [(type as? String) ?? ""]
            if !types.contains(where: { matches(value, type: $0) }) { found.append("\(path): not \(types)") }
        }
        if let branches = schema["oneOf"] as? [[String: Any]] {
            let passing = branches.filter { errors(value, $0, path: path).isEmpty }.count
            if passing != 1 { found.append("\(path): matches \(passing) oneOf branches") }
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let double = number.doubleValue
            if let minimum = schema["minimum"] as? Double, double < minimum { found.append("\(path): < \(minimum)") }
            if let maximum = schema["maximum"] as? Double, double > maximum { found.append("\(path): > \(maximum)") }
            if let minimum = schema["exclusiveMinimum"] as? Double, double <= minimum {
                found.append("\(path): ≤ \(minimum)")
            }
        }
        if let string = value as? String {
            if let minimum = schema["minLength"] as? Int, string.count < minimum { found.append("\(path): too short") }
            if let pattern = schema["pattern"] as? String, string.range(of: pattern, options: .regularExpression) == nil
            {
                found.append("\(path): does not match \(pattern)")
            }
        }
        if let array = value as? [Any] {
            if let maximum = schema["maxItems"] as? Int, array.count > maximum {
                found.append("\(path): too many items")
            }
            if let items = schema["items"] as? [String: Any] {
                for (index, item) in array.enumerated() { found += errors(item, items, path: "\(path)[\(index)]") }
            }
        }
        if let object = value as? [String: Any] {
            let properties = schema["properties"] as? [String: Any] ?? [:]
            for key in schema["required"] as? [String] ?? [] where object[key] == nil {
                found.append("\(path): missing \(key)")
            }
            for (key, member) in object {
                if let property = properties[key] as? [String: Any] {
                    found += errors(member, property, path: "\(path).\(key)")
                } else if schema["additionalProperties"] as? Bool == false {
                    found.append("\(path): unexpected \(key)")
                }
            }
        }
        return found
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    private func matches(_ value: Any, type: String) -> Bool {
        let isBool = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        switch type {
        case "object": return value is [String: Any]
        case "array": return value is [Any]
        case "string": return value is String
        case "boolean": return isBool
        case "null": return value is NSNull
        case "number": return value is NSNumber && !isBool
        case "integer":
            guard let number = value as? NSNumber, !isBool else { return false }
            return number.doubleValue.rounded() == number.doubleValue
        default: return false
        }
    }

    private func equal(_ lhs: Any, _ rhs: Any) -> Bool {
        (lhs as? NSObject)?.isEqual(rhs) ?? false
    }
}

private func json(_ data: Data) throws -> Any {
    try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
}

/// JSONC → JSON by dropping whole-line `//` comments (the example keeps comments on their own lines).
private func stripComments(_ text: String) -> Data {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    return Data(lines.joined(separator: "\n").utf8)
}

private func schema() throws -> MiniSchema {
    let data = try Data(contentsOf: repositoryRoot.appending(path: "Schema/magictouch-config.schema.json"))
    return MiniSchema(root: try #require(try json(data) as? [String: Any]))
}

@Test func configsValidateAgainstTheSchema() throws {
    let schema = try schema()
    let starter = try json(StarterPack.data())
    #expect(schema.errors(starter, schema.root) == [])
    let e2e = try json(Data(contentsOf: repositoryRoot.appending(path: "scripts/e2e-config.json")))
    #expect(schema.errors(e2e, schema.root) == [])
    let example = try String(contentsOf: repositoryRoot.appending(path: "config.example.jsonc"), encoding: .utf8)
    let exampleJSON = stripComments(example)
    #expect(schema.errors(try json(exampleJSON), schema.root) == [])
    // The example also loads without errors.
    let loaded = try ConfigLoader.load(data: exampleJSON)
    #expect(loaded.errors.map(\.description) == [])
}

@Test func schemaRejectsBrokenConfigs() throws {
    let schema = try schema()
    let rule = #"{"schemaVersion": 1, "rules": [{"name": "A", "trigger": TRIGGER, "action": ACTION}]}"#
    let broken: [String] = [
        rule.replacingOccurrences(of: "TRIGGER", with: #"{"fingers": 7, "gesture": "tap"}"#)
            .replacingOccurrences(of: "ACTION", with: #""none""#),
        rule.replacingOccurrences(of: "TRIGGER", with: #"{"fingers": 1, "gesture": {"type": "swipe"}}"#)
            .replacingOccurrences(of: "ACTION", with: #""none""#),
        rule.replacingOccurrences(of: "TRIGGER", with: #"{"fingers": 1, "gesture": "tap"}"#)
            .replacingOccurrences(of: "ACTION", with: #"{"type": "beep"}"#),
        #"{"schemaVersion": 1, "bogus": true}"#,
    ]
    for text in broken {
        #expect(!schema.errors(try json(Data(text.utf8)), schema.root).isEmpty, "\(text)")
    }
}
