import Foundation

/// Pretty-prints JSON for people: keys in a fixed, readable order (`$schema`, `schemaVersion`,
/// `settings`, `zones`, `profiles`, `rules`; then `id`, `name`, `enabled`, … `trigger`,
/// `action`), two-space indent, and empty arrays and objects on one line.
public enum ReadableJSON {
    /// The keys that come first, in this order. Other keys follow alphabetically.
    static let keyOrder = [
        "$schema", "schemaVersion", "settings", "zones", "profiles", "rules",
        "type", "id", "name", "enabled", "dryRun", "profileID", "priority", "cooldownMs", "fingers", "zoneID",
        "zoneMode", "gesture", "direction", "edge", "axis", "trigger", "action", "button", "count", "keyCode",
        "modifiers", "display", "key", "command", "bundleID", "rect", "x", "y", "width", "height", "color",
        "builtInPreset", "scope",
    ]

    /// Re-formats JSON data.
    public static func format(_ data: Data) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        var output = ""
        write(object, indent: 0, into: &output)
        return Data((output + "\n").utf8)
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    private static func write(_ value: Any, indent: Int, into output: inout String) {
        let pad = String(repeating: "  ", count: indent)
        let inner = String(repeating: "  ", count: indent + 1)
        switch value {
        case let dictionary as [String: Any]:
            guard !dictionary.isEmpty else {
                output += "{}"
                return
            }
            output += "{\n"
            let keys = dictionary.keys.sorted { order($0, $1) }
            for (index, key) in keys.enumerated() {
                output += inner + quote(key) + ": "
                write(dictionary[key] ?? NSNull(), indent: indent + 1, into: &output)
                output += index < keys.count - 1 ? ",\n" : "\n"
            }
            output += pad + "}"
        case let array as [Any]:
            guard !array.isEmpty else {
                output += "[]"
                return
            }
            if array.allSatisfy({ !($0 is [String: Any]) && !($0 is [Any]) }) {
                var items: [String] = []
                for item in array {
                    var text = ""
                    write(item, indent: 0, into: &text)
                    items.append(text)
                }
                output += "[" + items.joined(separator: ", ") + "]"
                return
            }
            output += "[\n"
            for (index, item) in array.enumerated() {
                output += inner
                write(item, indent: indent + 1, into: &output)
                output += index < array.count - 1 ? ",\n" : "\n"
            }
            output += pad + "]"
        case let string as String:
            output += quote(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                output += number.boolValue ? "true" : "false"
            } else if CFNumberIsFloatType(number) {
                let double = number.doubleValue
                output += double.rounded() == double && abs(double) < 1e15 ? String(Int(double)) : String(double)
            } else {
                output += number.stringValue
            }
        case is NSNull:
            output += "null"
        default:
            output += "null"
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    private static func order(_ lhs: String, _ rhs: String) -> Bool {
        let left = keyOrder.firstIndex(of: lhs) ?? Int.max
        let right = keyOrder.firstIndex(of: rhs) ?? Int.max
        return left != right ? left < right : lhs < rhs
    }

    private static func quote(_ string: String) -> String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        else { return "\"\"" }
        return (String(bytes: data, encoding: .utf8) ?? "")
    }
}
