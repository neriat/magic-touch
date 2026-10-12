import ConfigModel
import Foundation

/// A JSON value whose objects keep their key order, for writing edited rules back in the order
/// the user wrote them.
indirect enum OrderedJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([OrderedJSON])
    case object([(String, OrderedJSON)])

    static func == (lhs: OrderedJSON, rhs: OrderedJSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let left), .bool(let right)): left == right
        case (.number(let left), .number(let right)): left == right
        case (.string(let left), .string(let right)): left == right
        case (.array(let left), .array(let right)): left == right
        case (.object(let left), .object(let right)):
            left.count == right.count && zip(left, right).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: false
        }
    }

    /// The value without key order.
    var value: JSONValue {
        switch self {
        case .null: .null
        case .bool(let value): .bool(value)
        case .number(let value): .number(value)
        case .string(let value): .string(value)
        case .array(let elements): .array(elements.map(\.value))
        case .object(let members):
            .object(Dictionary(members.map { ($0.0, $0.1.value) }, uniquingKeysWith: { _, last in last }))
        }
    }

    // swiftlint:disable cyclomatic_complexity
    /// `value` laid out in the key order of `template` where keys match (recursively); keys that
    /// are new go last, in the editor's canonical order.
    static func merge(_ value: JSONValue, template: OrderedJSON?) -> OrderedJSON {
        switch value {
        case .null: return .null
        case .bool(let bool): return .bool(bool)
        case .number(let number): return .number(number)
        case .string(let string): return .string(string)
        case .array(let elements):
            var templates: [OrderedJSON] = []
            if case .array(let old) = template { templates = old }
            return .array(
                elements.enumerated().map { index, element in
                    merge(element, template: index < templates.count ? templates[index] : nil)
                })
        case .object(let members):
            var old: [(String, OrderedJSON)] = []
            if case .object(let previous) = template { old = previous }
            var result: [(String, OrderedJSON)] = []
            for (key, oldValue) in old {
                if let new = members[key] { result.append((key, merge(new, template: oldValue))) }
            }
            let known = Set(old.map(\.0))
            for key in members.keys.sorted(by: canonicalOrder) where !known.contains(key) {
                if let new = members[key] { result.append((key, merge(new, template: nil))) }
            }
            return .object(result)
        }
    }

    // swiftlint:enable cyclomatic_complexity

    /// The order new keys are written in.
    static let keyOrder = [
        "$schema", "schemaVersion", "settings", "zones", "profiles", "rules",
        "type", "id", "name", "enabled", "dryRun", "profile", "profileID", "priority", "cooldownMs", "trigger",
        "action", "feedback", "icon", "notes", "fingers", "zone", "zoneID", "zoneMode", "gesture", "thresholds",
        "claimEarly", "direction", "edge", "axis", "invert", "continuous", "side", "repeatIntervalMs", "button",
        "count", "keys", "keyCode", "modifiers", "display", "key", "target", "fine", "command", "bundleID",
        "toggle", "url", "path", "withAppBundleID", "source", "shell", "timeoutSec", "steps", "delayMs",
        "increase", "decrease", "rect", "x", "y", "width", "height", "color", "builtInPreset", "scope",
    ]

    static func canonicalOrder(_ lhs: String, _ rhs: String) -> Bool {
        let left = keyOrder.firstIndex(of: lhs) ?? Int.max
        let right = keyOrder.firstIndex(of: rhs) ?? Int.max
        return left != right ? left < right : lhs < rhs
    }
}

/// Writes ``OrderedJSON`` as text in the hand-written style of `config.json`: short values on
/// one line (`{ "type": "tap" }`), longer ones expanded with two-space indents.
enum JSONTextWriter {
    /// The widest line the writer aims for.
    static let lineWidth = 110

    /// `value` on one line.
    static func inline(_ value: OrderedJSON) -> String {
        switch value {
        case .null: return "null"
        case .bool(let bool): return bool ? "true" : "false"
        case .number(let number): return format(number)
        case .string(let string): return quote(string)
        case .array(let elements):
            return elements.isEmpty ? "[]" : "[" + elements.map(inline).joined(separator: ", ") + "]"
        case .object(let members):
            guard !members.isEmpty else { return "{}" }
            return "{ " + members.map { quote($0.0) + ": " + inline($0.1) }.joined(separator: ", ") + " }"
        }
    }

    /// `value` for a line indented by `indent` spaces whose first `used` columns are taken. With
    /// `expandTop`, an object or array is expanded one member per line even when it would fit.
    static func block(_ value: OrderedJSON, indent: Int, used: Int? = nil, expandTop: Bool = false) -> String {
        let flat = inline(value)
        if !expandTop, (used ?? indent) + flat.count <= lineWidth { return flat }
        let pad = String(repeating: " ", count: indent)
        let inner = String(repeating: " ", count: indent + 2)
        switch value {
        case .array(let elements) where !elements.isEmpty:
            let lines = elements.map { inner + block($0, indent: indent + 2) }
            return "[\n" + lines.joined(separator: ",\n") + "\n" + pad + "]"
        case .object(let members) where !members.isEmpty:
            let lines = members.map { key, member in
                let prefix = inner + quote(key) + ": "
                return prefix + block(member, indent: indent + 2, used: prefix.count)
            }
            return "{\n" + lines.joined(separator: ",\n") + "\n" + pad + "}"
        default:
            return flat
        }
    }

    static func format(_ number: Double) -> String {
        if number.rounded() == number, abs(number) < 1e15 { return String(Int(number)) }
        return String(number)
    }

    static func quote(_ string: String) -> String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        else { return "\"\"" }
        return (String(bytes: data, encoding: .utf8) ?? "")
    }
}
