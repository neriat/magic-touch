import ConfigModel
import Foundation

/// A JSON value parsed from text, remembering where every value sits in the source and the
/// order of object keys. The editor splices only the text of what it changes, so everything
/// else in a hand-edited `config.json` stays byte for byte as the user wrote it.
indirect enum SourceJSON: Sendable {
    /// An object member: its key and value.
    struct Member: Sendable {
        var key: String
        /// Where the key's opening quote is.
        var keyStart: Int
        var value: SourceJSON
    }

    case null(Range<Int>)
    case bool(Bool, Range<Int>)
    case number(Double, Range<Int>)
    case string(String, Range<Int>)
    case array([SourceJSON], Range<Int>)
    case object([Member], Range<Int>)

    /// The byte range of the value in the source.
    var range: Range<Int> {
        switch self {
        case .null(let range), .bool(_, let range), .number(_, let range), .string(_, let range),
            .array(_, let range), .object(_, let range):
            range
        }
    }

    /// The members of an object, or `nil`.
    var members: [Member]? {
        if case .object(let members, _) = self { return members }
        return nil
    }

    /// The elements of an array, or `nil`.
    var elements: [SourceJSON]? {
        if case .array(let elements, _) = self { return elements }
        return nil
    }

    /// The member named `key`.
    subscript(key: String) -> SourceJSON? {
        members?.first { $0.key == key }?.value
    }

    /// The value without positions (key order is lost).
    var value: JSONValue {
        switch self {
        case .null: .null
        case .bool(let value, _): .bool(value)
        case .number(let value, _): .number(value)
        case .string(let value, _): .string(value)
        case .array(let elements, _): .array(elements.map(\.value))
        case .object(let members, _):
            .object(Dictionary(members.map { ($0.key, $0.value.value) }, uniquingKeysWith: { _, last in last }))
        }
    }

    /// The value with its key order.
    var ordered: OrderedJSON {
        switch self {
        case .null: .null
        case .bool(let value, _): .bool(value)
        case .number(let value, _): .number(value)
        case .string(let value, _): .string(value)
        case .array(let elements, _): .array(elements.map(\.ordered))
        case .object(let members, _): .object(members.map { ($0.key, $0.value.ordered) })
        }
    }
}

/// Why source text is not JSON.
struct SourceJSONError: Error, CustomStringConvertible {
    var description: String
}

/// A small JSON parser that records byte ranges (``SourceJSON``).
struct SourceJSONParser {
    private let bytes: [UInt8]
    private var index = 0

    /// Parses `bytes`; the whole input must be one JSON value (surrounding whitespace allowed).
    static func parse(_ bytes: [UInt8]) throws(SourceJSONError) -> SourceJSON {
        var parser = SourceJSONParser(bytes: bytes)
        // A UTF-8 byte order mark is allowed before the value.
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { parser.index = 3 }
        parser.skipWhitespace()
        let value = try parser.parseValue(depth: 0)
        parser.skipWhitespace()
        guard parser.index == bytes.count else { throw parser.error("unexpected text after the value") }
        return value
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private func error(_ message: String) -> SourceJSONError {
        SourceJSONError(description: "\(message) at byte \(index)")
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[index]) { index += 1 }
    }

    private mutating func parseValue(depth: Int) throws(SourceJSONError) -> SourceJSON {
        guard depth < 512 else { throw error("nested too deeply") }
        guard index < bytes.count else { throw error("unexpected end") }
        let start = index
        switch bytes[index] {
        case UInt8(ascii: "{"): return try parseObject(depth: depth)
        case UInt8(ascii: "["): return try parseArray(depth: depth)
        case UInt8(ascii: "\""):
            let string = try parseString()
            return .string(string, start..<index)
        case UInt8(ascii: "t"):
            try expect("true")
            return .bool(true, start..<index)
        case UInt8(ascii: "f"):
            try expect("false")
            return .bool(false, start..<index)
        case UInt8(ascii: "n"):
            try expect("null")
            return .null(start..<index)
        default:
            return .number(try parseNumber(), start..<index)
        }
    }

    private mutating func expect(_ word: String) throws(SourceJSONError) {
        let utf8 = Array(word.utf8)
        guard index + utf8.count <= bytes.count, Array(bytes[index..<index + utf8.count]) == utf8 else {
            throw error("expected \(word)")
        }
        index += utf8.count
    }

    private mutating func parseObject(depth: Int) throws(SourceJSONError) -> SourceJSON {
        let start = index
        index += 1
        var members: [SourceJSON.Member] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
            index += 1
            return .object(members, start..<index)
        }
        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw error("expected a key") }
            let keyStart = index
            let key = try parseString()
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw error("expected :") }
            index += 1
            skipWhitespace()
            members.append(.init(key: key, keyStart: keyStart, value: try parseValue(depth: depth + 1)))
            skipWhitespace()
            guard index < bytes.count else { throw error("unexpected end in an object") }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
            } else if bytes[index] == UInt8(ascii: "}") {
                index += 1
                return .object(members, start..<index)
            } else {
                throw error("expected , or }")
            }
        }
    }

    private mutating func parseArray(depth: Int) throws(SourceJSONError) -> SourceJSON {
        let start = index
        index += 1
        var elements: [SourceJSON] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
            index += 1
            return .array(elements, start..<index)
        }
        while true {
            skipWhitespace()
            elements.append(try parseValue(depth: depth + 1))
            skipWhitespace()
            guard index < bytes.count else { throw error("unexpected end in an array") }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
            } else if bytes[index] == UInt8(ascii: "]") {
                index += 1
                return .array(elements, start..<index)
            } else {
                throw error("expected , or ]")
            }
        }
    }

    private mutating func parseString() throws(SourceJSONError) -> String {
        let start = index
        index += 1
        var hasEscape = false
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\\") {
                hasEscape = true
                index += 2
                continue
            }
            if byte == UInt8(ascii: "\"") {
                index += 1
                let slice = Array(bytes[start..<index])
                if !hasEscape { return (String(bytes: slice.dropFirst().dropLast(), encoding: .utf8) ?? "") }
                guard let string = try? JSONDecoder().decode(String.self, from: Data(slice)) else {
                    throw error("invalid string escape")
                }
                return string
            }
            if byte < 0x20 { throw error("control character in a string") }
            index += 1
        }
        throw error("unterminated string")
    }

    private mutating func parseNumber() throws(SourceJSONError) -> Double {
        let start = index
        let allowed = Set("+-0123456789.eE".utf8)
        while index < bytes.count, allowed.contains(bytes[index]) { index += 1 }
        guard index > start, let number = Double((String(bytes: bytes[start..<index], encoding: .utf8) ?? "")) else {
            throw error("invalid value")
        }
        return number
    }
}
