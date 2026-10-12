import ConfigModel
import ConfigStore
import Foundation
import RuleEditing

/// Fixture data for the editor's SwiftUI previews: a temporary config file, never the user's.
@MainActor
enum PreviewData {
    /// A config with a few rules of each kind, a profile, a conflict and an invalid rule.
    static let config = """
        {
          "$schema": "https://neriat.github.io/magic-touch/schema/v1.json",
          "schemaVersion": 1,
          "profiles": [{ "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } }],
          "rules": [
            { "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" },
              "action": { "type": "mouseClick", "button": "middle" } },
            { "name": "Volume Strip", "trigger": { "fingers": 2, "zone": "Right Edge",
              "gesture": { "type": "slide", "axis": "vertical" } },
              "action": { "type": "adjust", "target": "volume" } },
            { "name": "Launch Terminal", "dryRun": true, "trigger": { "fingers": 2, "zone": "Left Edge",
              "gesture": { "type": "swipe", "direction": "up" } },
              "action": { "type": "openApp", "bundleID": "com.apple.Terminal", "toggle": true } },
            { "name": "Mission Control", "trigger": { "fingers": 4, "gesture": { "type": "swipe", "direction": "up" } },
              "action": { "type": "system", "command": "missionControl" } },
            { "name": "Overview", "trigger": { "fingers": 4, "gesture": { "type": "swipe", "direction": "up" } },
              "action": { "type": "keyShortcut", "keys": "ctrl+up" } },
            { "name": "Close Tab", "profile": "Safari", "trigger": { "fingers": 3, "zone": "Top Edge",
              "gesture": { "type": "swipe", "direction": "down" } },
              "action": { "type": "keyShortcut", "keys": "cmd+w" } },
            { "name": "Say Hello", "trigger": { "fingers": 5, "gesture": "longPress" },
              "action": { "type": "shell", "command": "say hello" } },
            { "name": "Broken", "trigger": { "fingers": 7, "gesture": "tap" }, "action": "none" }
          ]
        }
        """

    /// A context over a temporary copy of `config`.
    static func context(config: String = config) -> EditorContext {
        let folder = FileManager.default.temporaryDirectory.appending(path: "MagicTouchPreview-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "config.json")
        try? Data(config.utf8).write(to: url)
        let model = RuleEditorModel(store: ConfigStore(url: url))
        return EditorContext(model: model, runtime: nil)
    }

    /// A context with the rule named `name` selected.
    static func context(selecting name: String) -> EditorContext {
        let context = context()
        if let entry = context.snapshot?.entries.first(where: { $0.name == name }) {
            context.model.selection = [entry.id]
        }
        return context
    }

    /// The rule named `name` of the fixture.
    static func rule(_ name: String) -> Rule {
        let snapshot = try? EditorSnapshot(data: Data(config.utf8))
        return snapshot?.config.rules.first { $0.name == name }
            ?? Rule(name: name, profileID: UUID(), trigger: Trigger(fingers: 3, gesture: .tap))
    }
}
