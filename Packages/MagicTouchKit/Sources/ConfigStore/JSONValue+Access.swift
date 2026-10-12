import ConfigModel
import Foundation

extension JSONValue {
    /// The members of an object, or `nil`.
    var objectValue: [String: JSONValue]? {
        if case .object(let members) = self { return members }
        return nil
    }

    /// The elements of an array, or `nil`.
    var arrayValue: [JSONValue]? {
        if case .array(let elements) = self { return elements }
        return nil
    }

    /// The string, or `nil`.
    var stringValue: String? {
        if case .string(let string) = self { return string }
        return nil
    }

    /// The number as an integer when it is whole, or `nil`.
    var intValue: Int? {
        if case .number(let number) = self, number.rounded() == number, abs(number) < 1e15 { return Int(number) }
        return nil
    }

    /// The boolean, or `nil`.
    var boolValue: Bool? {
        if case .bool(let bool) = self { return bool }
        return nil
    }

    /// A short name of the value's JSON type, for messages.
    var jsonTypeName: String {
        switch self {
        case .null: "null"
        case .bool: "a boolean"
        case .number: "a number"
        case .string: "a string"
        case .array: "an array"
        case .object: "an object"
        }
    }

    /// Decodes a `Decodable` value from this JSON.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }

    /// Parses JSON data into a value.
    static func parse(_ data: Data) throws(ConfigLoadError) -> JSONValue {
        do {
            _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            let nsError = error as NSError
            let detail = nsError.userInfo[NSDebugDescriptionErrorKey] as? String ?? nsError.localizedDescription
            throw .syntax(detail)
        }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw .syntax(String(describing: error))
        }
    }
}

/// Turns a `DecodingError` into a field path and a readable message.
enum DecodingErrorFormatter {
    static func describe(_ error: any Error, prefix: String? = nil) -> (field: String?, message: String) {
        guard let error = error as? DecodingError else { return (prefix, String(describing: error)) }
        switch error {
        case .keyNotFound(let key, let context):
            return (path(prefix, context.codingPath + [key]), "is missing")
        case .typeMismatch(let type, let context):
            return (path(prefix, context.codingPath), "should be \(typeName(type))")
        case .valueNotFound(let type, let context):
            return (path(prefix, context.codingPath), "should be \(typeName(type)), not null")
        case .dataCorrupted(let context):
            return (path(prefix, context.codingPath), readable(context.debugDescription))
        @unknown default:
            return (prefix, String(describing: error))
        }
    }

    private static func path(_ prefix: String?, _ keys: [any CodingKey]) -> String? {
        var parts: [String] = prefix.map { [$0] } ?? []
        for key in keys {
            if let index = key.intValue {
                if parts.isEmpty { parts.append("[\(index)]") } else { parts[parts.count - 1] += "[\(index)]" }
            } else {
                parts.append(key.stringValue)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ".")
    }

    private static func typeName(_ type: Any.Type) -> String {
        switch type {
        case is String.Type: "a string"
        case is Bool.Type: "true or false"
        case is Int.Type, is UInt16.Type, is UInt64.Type: "a whole number"
        case is Double.Type: "a number"
        default: "\(type)"
        }
    }

    /// "Cannot initialize Direction from invalid String value sideways" → "invalid value \"sideways\"".
    private static func readable(_ description: String) -> String {
        let marker = "from invalid String value "
        if let range = description.range(of: marker) {
            let value = description[range.upperBound...]
            let typeStart = description.range(of: "Cannot initialize ")?.upperBound
            let typeName = typeStart.map {
                String(description[$0..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let allowed = typeName.flatMap { allowedValues[$0] }.map { " (use \($0))" } ?? ""
            return "invalid value \"\(value)\"\(allowed)"
        }
        return description
    }

    private static let allowedValues: [String: String] = [
        "Direction": Direction.allCases.map(\.rawValue).joined(separator: ", "),
        "Edge": Edge.allCases.map(\.rawValue).joined(separator: ", "),
        "Axis": Axis.allCases.map(\.rawValue).joined(separator: ", "),
        "PinchDirection": PinchDirection.allCases.map(\.rawValue).joined(separator: ", "),
        "RotateDirection": RotateDirection.allCases.map(\.rawValue).joined(separator: ", "),
        "Side": Side.allCases.map(\.rawValue).joined(separator: ", "),
        "MouseButton": MouseButton.allCases.map(\.rawValue).joined(separator: ", "),
        "Modifier": Modifier.allCases.map(\.rawValue).joined(separator: ", "),
        "SystemKey": SystemKey.allCases.map(\.rawValue).joined(separator: ", "),
        "AdjustTarget": AdjustTarget.allCases.map(\.rawValue).joined(separator: ", "),
        "WindowCommand": WindowCommand.allCases.map(\.rawValue).joined(separator: ", "),
        "ZoneMode": ZoneMode.allCases.map(\.rawValue).joined(separator: ", "),
        "ZonePreset": ZonePreset.allCases.map(\.rawValue).joined(separator: ", "),
    ]
}
