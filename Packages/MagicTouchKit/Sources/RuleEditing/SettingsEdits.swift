import ConfigModel
import ConfigStore
import Foundation

/// The edits of the Settings screen (docs/07 §6) to the `"settings"` object of `config.json`,
/// as pure functions from a snapshot to new file data. Like every GUI edit they rewrite only the
/// members that change (docs/06 §1.2): a setting the file never mentions is added next to the
/// others, one it has is rewritten in place, and everything else stays byte for byte.
public enum SettingsEdits {
    /// Why an edit cannot be made.
    public typealias Failure = ConfigDocument.EditError

    /// The settings members the Gestures section resets ("Reset all to defaults").
    public static let gestureKeys = ["thresholds", "palmRejection", "ignoreAfterTypingMs"]

    /// Applies `change` to the file's settings and writes only the members that differ.
    public static func update(in snapshot: EditorSnapshot, _ change: (inout Settings) -> Void) throws(Failure)
        -> Data
    {
        let old = snapshot.config.settings
        var new = old
        change(&new)
        try validate(new)
        var document = snapshot.document
        for (path, value) in changes(from: json(old), to: json(new), path: ["settings"]) {
            if let value {
                try document.setValue(value, at: path)
            } else {
                try document.removeValue(at: path)
            }
        }
        return document.data
    }

    /// Removes the gesture settings (every threshold, palm rejection and ignore-after-typing), so
    /// they take their defaults again.
    public static func resetGestureSettings(in snapshot: EditorSnapshot) throws(Failure) -> Data {
        var document = snapshot.document
        for key in gestureKeys { try document.removeValue(at: ["settings", key]) }
        return document.data
    }

    /// Refuses values the engine can't use.
    static func validate(_ settings: Settings) throws(Failure) {
        let thresholds = settings.thresholds
        let doubles = SettingsCatalog.thresholds.map { thresholds[keyPath: $0.keyPath] }
        guard doubles.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw Failure("thresholds must be positive numbers")
        }
        guard (0...10_000).contains(settings.ignoreAfterTypingMs) else {
            throw Failure("ignore-after-typing must be between 0 and 10000 ms")
        }
    }

    /// The members that differ between `old` and `new`, as `(path, value)`; a `nil` value means
    /// the member goes away. Objects are compared member by member; anything else as a whole.
    static func changes(from old: JSONValue, to new: JSONValue, path: [String]) -> [([String], JSONValue?)] {
        guard case .object(let before) = old, case .object(let after) = new else {
            return old == new ? [] : [(path, new)]
        }
        var result: [([String], JSONValue?)] = []
        for key in Set(before.keys).union(after.keys).sorted() {
            switch (before[key], after[key]) {
            case (nil, let value?): result.append((path + [key], value))
            case (.some, nil): result.append((path + [key], nil))
            case (let previous?, let value?): result += changes(from: previous, to: value, path: path + [key])
            case (nil, nil): break
            }
        }
        return result
    }

    static func json(_ settings: Settings) -> JSONValue {
        RuleWriter.encode(settings)
    }
}

extension RuleEditorModel {
    /// Changes settings and saves only what changed (docs/07 §6).
    @discardableResult
    public func updateSettings(_ actionName: String = "Change Setting", _ change: @escaping (inout Settings) -> Void)
        -> Bool
    {
        perform(actionName) { try SettingsEdits.update(in: $0, change) } != nil
    }

    /// Puts every gesture setting back to its default ("Reset all to defaults").
    @discardableResult
    public func resetGestureSettings() -> Bool {
        perform("Reset Gesture Settings") { try SettingsEdits.resetGestureSettings(in: $0) } != nil
    }
}
