/// An arbitrary JSON value.
///
/// Used to keep unknown gesture, action and system-command types intact (docs/06 §4): a config
/// written by a newer Magic Touch decodes to `.unsupported(raw:)` and encodes back unchanged.
public enum JSONValue: Codable, Sendable, Hashable {
    /// `null`.
    case null
    /// `true` or `false`.
    case bool(Bool)
    /// A number.
    case number(Double)
    /// A string.
    case string(String)
    /// An array.
    case array([JSONValue])
    /// An object.
    case object([String: JSONValue])

    /// Decodes any JSON value.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    /// Encodes the value as it was decoded.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The `"type"` member of an object, if there is one.
    public var typeName: String? {
        if case .object(let members) = self, case .string(let name) = members["type"] { return name }
        return nil
    }
}

/// A coding key built from any string. Used by the discriminated-union `Codable`
/// implementations, which are keyed by `"type"` (docs/06 §2).
struct AnyCodingKey: CodingKey, ExpressibleByStringLiteral {
    var stringValue: String
    var intValue: Int? { nil }

    init(_ string: String) {
        stringValue = string
    }

    init(stringLiteral value: String) {
        stringValue = value
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

/// Decodes a discriminated union: reads `"type"`, then calls `body` with the keyed container.
/// `body` returns `nil` for an unknown type, and the whole value is then kept as raw JSON.
func decodeUnion<T>(
    from decoder: any Decoder,
    unsupported: (JSONValue) -> T,
    body: (String, KeyedDecodingContainer<AnyCodingKey>) throws -> T?
) throws -> T {
    let raw = try JSONValue(from: decoder)
    guard let type = raw.typeName else { return unsupported(raw) }
    let container = try decoder.container(keyedBy: AnyCodingKey.self)
    return try body(type, container) ?? unsupported(raw)
}
