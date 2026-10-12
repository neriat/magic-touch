import ConfigModel
import ConfigStore
import Foundation

@testable import RuleEditing

/// A config written the way a user writes one by hand: `$schema`, names instead of IDs, `keys`
/// strings, short forms, a profile by name, an unknown key, an unsupported action type and an
/// invalid rule.
let userConfig = """
    {
      "$schema": "https://neriat.github.io/magic-touch/schema/v1.json",
      "schemaVersion": 1,
      "settings": { "hud": { "enabled": true } },
      "zones": [
        "rightEdge",
        { "name": "Knob", "rect": { "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2 }, "color": "#FF0000" }
      ],
      "profiles": [
        { "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } }
      ],
      "rules": [
        { "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" }, "action": "none" },
        {
          "name": "Close Tab",
          "profile": "Safari",
          "trigger": { "fingers": 3, "zone": "Top Edge", "gesture": { "type": "swipe", "direction": "down" } },
          "action": { "type": "keyShortcut", "keys": "cmd+w" },
          "notes": "keep me"
        },
        {
          "name": "Volume Strip",
          "trigger": { "fingers": 2, "zone": "Right Edge", "gesture": { "type": "slide", "axis": "vertical" } },
          "action": { "type": "adjust", "target": "volume" }
        },
        {
          "name": "Future",
          "trigger": { "fingers": 4, "zone": "Knob", "gesture": "tap" },
          "action": { "type": "teleport", "where": "moon" }
        },
        { "name": "Broken", "trigger": { "fingers": 9, "gesture": "tap" }, "action": "none" }
      ]
    }

    """

func snapshot(_ text: String = userConfig) throws -> EditorSnapshot {
    try EditorSnapshot(data: Data(text.utf8))
}

func text(_ data: Data) -> String {
    (String(bytes: data, encoding: .utf8) ?? "")
}

extension EditorSnapshot {
    func rule(named name: String) -> Rule? {
        config.rules.first { $0.name == name }
    }
}

/// A temporary folder with a config file, removed by `cleanUp()`.
struct TemporaryConfig {
    let folder: URL
    let url: URL

    init(_ text: String = userConfig) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "RuleEditingTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: "config.json")
        try Data(text.utf8).write(to: url)
    }

    func read() throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}
