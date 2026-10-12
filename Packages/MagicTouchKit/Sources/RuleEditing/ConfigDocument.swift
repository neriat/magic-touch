import ConfigModel
import ConfigStore
import Foundation

/// The text of `config.json`, edited in place (docs/06 §1.2).
///
/// Every edit rewrites only the array it changes, and inside it only the elements it changes:
/// untouched rules, zones, `"$schema"`, unknown keys and formatting stay byte for byte as they
/// were. Changed elements keep their key order; new ones are written in the hand-editable form.
public struct ConfigDocument: Sendable {
    /// The file contents.
    public internal(set) var data: Data
    var bytes: [UInt8]
    var root: SourceJSON

    /// Why the document cannot be edited.
    public struct EditError: Error, Sendable, CustomStringConvertible, Equatable {
        /// What went wrong.
        public var description: String

        /// Creates an error.
        public init(_ description: String) {
            self.description = description
        }
    }

    /// Parses `data`. Fails when it is not JSON or the top level is not an object.
    public init(data: Data) throws(EditError) {
        self.data = data
        bytes = Array(data)
        do {
            root = try SourceJSONParser.parse(bytes)
        } catch {
            throw EditError("config.json is not valid JSON (\(error.description))")
        }
        guard root.members != nil else { throw EditError("the top level of config.json must be an object") }
    }

    /// The raw rule objects, in file order.
    public var rules: [JSONValue] { (root["rules"]?.elements ?? []).map(\.value) }

    /// The raw zone objects (or preset names), in file order.
    public var zones: [JSONValue] { (root["zones"]?.elements ?? []).map(\.value) }

    /// The raw profile objects, in file order.
    public var profiles: [JSONValue] { (root["profiles"]?.elements ?? []).map(\.value) }

    /// The number of rules in the file.
    public var ruleCount: Int { root["rules"]?.elements?.count ?? 0 }

    /// The exact text of rule `index`.
    public func ruleText(at index: Int) -> String? {
        guard let element = root["rules"]?.elements?[safe: index] else { return nil }
        return (String(bytes: bytes[element.range], encoding: .utf8) ?? "")
    }

    /// How a rewritten array element is laid out.
    enum Layout {
        /// Keep the original text.
        case original(Int)
        /// A new or changed value; `expanded` writes one member per line.
        case value(OrderedJSON, expanded: Bool)
    }

    // MARK: Rules

    /// Replaces rule `index` with `value`, keeping the old key order and layout.
    public mutating func replaceRule(at index: Int, with value: JSONValue) throws(EditError) {
        try replace(in: "rules", at: index, with: value)
    }

    /// Inserts `values` before rule `index` (or at the end).
    public mutating func insertRules(_ values: [JSONValue], at index: Int? = nil) throws(EditError) {
        try insert(values, in: "rules", at: index)
    }

    /// Removes the rules at `indices`.
    public mutating func removeRules(at indices: IndexSet) throws(EditError) {
        let count = ruleCount
        let layout = (0..<count).filter { !indices.contains($0) }.map { Layout.original($0) }
        try rebuild("rules", layout)
    }

    /// Puts the rules in a new order: `order[i]` is the old index of the rule that goes at `i`.
    public mutating func reorderRules(_ order: [Int]) throws(EditError) {
        guard order.sorted() == Array(0..<ruleCount) else { throw EditError("invalid rule order") }
        try rebuild("rules", order.map { .original($0) })
    }

    // MARK: Zones

    /// Replaces zone `index` with `value`.
    public mutating func replaceZone(at index: Int, with value: JSONValue) throws(EditError) {
        try replace(in: "zones", at: index, with: value)
    }

    /// Appends a zone.
    public mutating func appendZone(_ value: JSONValue) throws(EditError) {
        try insert([value], in: "zones", at: nil)
    }

    /// Removes the zones at `indices`.
    public mutating func removeZones(at indices: IndexSet) throws(EditError) {
        let count = root["zones"]?.elements?.count ?? 0
        let layout = (0..<count).filter { !indices.contains($0) }.map { Layout.original($0) }
        try rebuild("zones", layout)
    }

    // MARK: Profiles

    /// Replaces profile `index` with `value`.
    public mutating func replaceProfile(at index: Int, with value: JSONValue) throws(EditError) {
        try replace(in: "profiles", at: index, with: value)
    }

    /// Appends a profile.
    public mutating func appendProfile(_ value: JSONValue) throws(EditError) {
        try insert([value], in: "profiles", at: nil)
    }

    /// Removes the profiles at `indices`.
    public mutating func removeProfiles(at indices: IndexSet) throws(EditError) {
        let count = root["profiles"]?.elements?.count ?? 0
        let layout = (0..<count).filter { !indices.contains($0) }.map { Layout.original($0) }
        try rebuild("profiles", layout)
    }

    // MARK: Generic array edits

    private mutating func replace(in key: String, at index: Int, with value: JSONValue) throws(EditError) {
        guard let elements = root[key]?.elements, index >= 0, index < elements.count else {
            throw EditError("\(key)[\(index)] no longer exists (config.json changed)")
        }
        let original = elements[index]
        let multiLine = bytes[original.range].contains(0x0A)
        var layout = (0..<elements.count).map { Layout.original($0) }
        layout[index] = .value(OrderedJSON.merge(value, template: original.ordered), expanded: multiLine)
        try rebuild(key, layout)
    }

    private mutating func insert(_ values: [JSONValue], in key: String, at index: Int?) throws(EditError) {
        let elements = root[key]?.elements ?? []
        let expanded = elements.first.map { bytes[$0.range].contains(0x0A) } ?? true
        var layout = (0..<elements.count).map { Layout.original($0) }
        let position = min(max(index ?? elements.count, 0), elements.count)
        let new = values.map { value in
            let ordered = OrderedJSON.merge(value, template: nil)
            let long = JSONTextWriter.inline(ordered).count > JSONTextWriter.lineWidth
            return Layout.value(ordered, expanded: expanded || long)
        }
        layout.insert(contentsOf: new, at: position)
        try rebuild(key, layout)
    }

    /// Rewrites root array `key` from `layout`, keeping the text before the first element and
    /// after the last one. Adds the key when it is missing.
    private mutating func rebuild(_ key: String, _ layout: [Layout]) throws(EditError) {
        guard let rootMembers = root.members else { throw EditError("the top level must be an object") }
        if let member = rootMembers.first(where: { $0.key == key }) {
            guard case .array(let elements, let range) = member.value else {
                throw EditError("\"\(key)\" in config.json must be an array")
            }
            let lineIndent = indentation(ofLineAt: member.keyStart)
            let text = arrayText(elements: elements, range: range, layout: layout, closingIndent: lineIndent)
            splice(range, with: text)
        } else {
            guard !layout.isEmpty else { return }
            let memberIndent = rootMembers.first.map { column(of: $0.keyStart) } ?? 2
            let arrayText = arrayText(elements: [], range: 0..<0, layout: layout, closingIndent: memberIndent)
            let pad = String(repeating: " ", count: memberIndent)
            let entry = pad + JSONTextWriter.quote(key) + ": " + arrayText
            if let last = rootMembers.last {
                splice(last.value.range.upperBound..<last.value.range.upperBound, with: ",\n" + entry)
            } else {
                splice(root.range, with: "{\n" + entry + "\n}")
            }
        }
        try reparse()
    }

    private func arrayText(elements: [SourceJSON], range: Range<Int>, layout: [Layout], closingIndent: Int) -> String {
        guard !layout.isEmpty else { return "[]" }
        let multiLine = elements.isEmpty || bytes[range].contains(0x0A)
        let elementIndent =
            elements.first.map { column(of: $0.range.lowerBound) } ?? (closingIndent + 2)
        let texts = layout.map { item in
            switch item {
            case .original(let index):
                return (String(bytes: bytes[elements[index].range], encoding: .utf8) ?? "")
            case .value(let value, let expanded):
                return multiLine && expanded
                    ? JSONTextWriter.block(value, indent: elementIndent, expandTop: true)
                    : JSONTextWriter.inline(value)
            }
        }
        guard let first = elements.first, let last = elements.last else {
            let pad = String(repeating: " ", count: elementIndent)
            return "[\n" + pad + texts.joined(separator: ",\n" + pad) + "\n"
                + String(repeating: " ", count: closingIndent) + "]"
        }
        let prefix = (String(bytes: bytes[(range.lowerBound + 1)..<first.range.lowerBound], encoding: .utf8) ?? "")
        let suffix = (String(bytes: bytes[last.range.upperBound..<(range.upperBound - 1)], encoding: .utf8) ?? "")
        let separator = multiLine ? ",\n" + String(repeating: " ", count: elementIndent) : ", "
        return "[" + prefix + texts.joined(separator: separator) + suffix + "]"
    }

    // MARK: Text helpers

    /// The column of byte `offset` (bytes since the previous newline).
    func column(of offset: Int) -> Int {
        var start = offset
        while start > 0, bytes[start - 1] != 0x0A { start -= 1 }
        return offset - start
    }

    /// The leading whitespace of the line containing `offset`.
    func indentation(ofLineAt offset: Int) -> Int {
        var start = offset
        while start > 0, bytes[start - 1] != 0x0A { start -= 1 }
        var end = start
        while end < bytes.count, bytes[end] == 0x20 || bytes[end] == 0x09 { end += 1 }
        return end - start
    }

    mutating func splice(_ range: Range<Int>, with text: String) {
        bytes.replaceSubrange(range, with: Array(text.utf8))
    }

    mutating func reparse() throws(EditError) {
        do {
            root = try SourceJSONParser.parse(bytes)
        } catch {
            throw EditError("internal error: the edited config is not JSON (\(error.description))")
        }
        data = Data(bytes)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
