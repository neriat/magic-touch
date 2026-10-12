import ConfigModel
import Foundation

/// Edits of single object members, such as `settings.hud.enabled` (docs/06 §1.2): only the
/// member's own text is rewritten, inserted or removed; the rest of the file stays byte for byte.
extension ConfigDocument {
    /// The value at `path` (object keys from the top level), or `nil` when it is not there.
    public func value(at path: [String]) -> JSONValue? {
        node(at: path)?.value
    }

    func node(at path: [String]) -> SourceJSON? {
        var node: SourceJSON? = root
        for key in path { node = node?[key] }
        return node
    }

    /// Sets the member at `path` to `value`, creating the objects on the way when they are
    /// missing. An existing member keeps its place and, for objects, its key order.
    public mutating func setValue(_ value: JSONValue, at path: [String]) throws(EditError) {
        guard !path.isEmpty else { throw EditError("internal error: an empty member path") }
        var parent = root
        var depth = 0
        while depth < path.count - 1, let child = parent[path[depth]] {
            guard child.members != nil else {
                // A member that should be an object but isn't (`"settings": null`): replace it.
                replaceText(of: child, with: nested(value, keys: path[(depth + 1)...]))
                try reparse()
                return
            }
            parent = child
            depth += 1
        }
        guard parent.members != nil else {
            throw EditError("\"\(path[..<depth].joined(separator: "."))\" in config.json must be an object")
        }
        let key = path[depth]
        if depth == path.count - 1, let existing = parent[key] {
            replaceText(of: existing, with: value)
        } else {
            insertMember(key, nested(value, keys: path[(depth + 1)...]), into: parent)
        }
        try reparse()
    }

    /// Removes the member at `path`. An object that becomes empty is removed too (except the
    /// top level). Nothing happens when the member is not there.
    public mutating func removeValue(at path: [String]) throws(EditError) {
        guard let key = path.last, let parent = node(at: Array(path.dropLast())),
            case .object(let members, let range) = parent,
            let index = members.firstIndex(where: { $0.key == key })
        else { return }
        if members.count == 1 {
            if path.count > 1 {
                try removeValue(at: Array(path.dropLast()))
                return
            }
            splice(range, with: "{}")
        } else if index == members.count - 1 {
            splice(members[index - 1].value.range.upperBound..<members[index].value.range.upperBound, with: "")
        } else {
            splice(members[index].keyStart..<members[index + 1].keyStart, with: "")
        }
        try reparse()
    }

    // MARK: Helpers

    /// `value` wrapped in one object per key: `{"a": {"b": value}}` for `["a", "b"]`.
    private func nested(_ value: JSONValue, keys: ArraySlice<String>) -> JSONValue {
        keys.reversed().reduce(value) { inner, key in .object([key: inner]) }
    }

    /// Rewrites the text of `node` as `value`, in its key order and layout.
    private mutating func replaceText(of node: SourceJSON, with value: JSONValue) {
        let start = node.range.lowerBound
        let ordered = OrderedJSON.merge(value, template: node.ordered)
        let indent = indentation(ofLineAt: start)
        let expanded = bytes[node.range].contains(0x0A) && ordered.isContainer
        let text =
            expanded
            ? JSONTextWriter.block(ordered, indent: indent, expandTop: true)
            : JSONTextWriter.block(ordered, indent: indent, used: column(of: start))
        splice(node.range, with: text)
    }

    /// Adds `"key": value` to `object`: at the end, or in the canonical place for the top level
    /// (`"settings"` after `"schemaVersion"`), one per line when the object is laid out that way.
    private mutating func insertMember(_ key: String, _ value: JSONValue, into object: SourceJSON) {
        guard case .object(let members, let range) = object else { return }
        let ordered = OrderedJSON.merge(value, template: nil)
        guard let first = members.first, let last = members.last else {
            let text = JSONTextWriter.block(
                .object([(key, ordered)]), indent: indentation(ofLineAt: range.lowerBound),
                used: column(of: range.lowerBound))
            splice(range, with: text)
            return
        }
        var after: SourceJSON.Member? = last
        if object.range == root.range {
            after = members.last { OrderedJSON.canonicalOrder($0.key, key) }
        }
        let multiLine = bytes[range.lowerBound..<first.keyStart].contains(0x0A)
        if multiLine {
            let column = column(of: first.keyStart)
            let pad = String(repeating: " ", count: column)
            let prefix = JSONTextWriter.quote(key) + ": "
            let member = prefix + JSONTextWriter.block(ordered, indent: column, used: column + prefix.count)
            if let after {
                splice(after.value.range.upperBound..<after.value.range.upperBound, with: ",\n" + pad + member)
            } else {
                splice(first.keyStart..<first.keyStart, with: member + ",\n" + pad)
            }
        } else {
            let member = JSONTextWriter.quote(key) + ": " + JSONTextWriter.inline(ordered)
            if let after {
                splice(after.value.range.upperBound..<after.value.range.upperBound, with: ", " + member)
            } else {
                splice(first.keyStart..<first.keyStart, with: member + ", ")
            }
        }
    }
}

extension OrderedJSON {
    /// Whether the value is an object or an array.
    var isContainer: Bool {
        switch self {
        case .object, .array: true
        default: false
        }
    }
}
