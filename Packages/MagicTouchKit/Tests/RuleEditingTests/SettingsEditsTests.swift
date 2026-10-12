// swiftlint:disable line_length
import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

/// The text outside the `"settings"` member, for byte-for-byte checks.
private func outsideSettings(_ data: Data) -> String {
    let string = text(data)
    guard let start = string.range(of: "\"settings\"")?.lowerBound,
        let end = string.range(of: "\"zones\"", range: start..<string.endIndex)?.lowerBound
    else { return string }
    return String(string[..<start]) + String(string[end...])
}

@Suite struct ConfigDocumentMemberTests {
    @Test func settingAMemberSplicesOnlyItsValue() throws {
        var document = try ConfigDocument(data: Data(userConfig.utf8))
        try document.setValue(.bool(false), at: ["settings", "hud", "enabled"])
        #expect(
            text(document.data)
                == userConfig.replacingOccurrences(of: #""enabled": true }"#, with: #""enabled": false }"#))
    }

    @Test func missingMembersAreInsertedNextToTheOthers() throws {
        var document = try ConfigDocument(data: Data(userConfig.utf8))
        try document.setValue(.string("top"), at: ["settings", "hud", "position"])
        try document.setValue(.number(0.2), at: ["settings", "thresholds", "swipeMinDistance"])
        #expect(
            text(document.data).contains(
                #""settings": { "hud": { "enabled": true, "position": "top" }, "thresholds": { "swipeMinDistance": 0.2 } },"#
            ))
        #expect(outsideSettings(document.data) == outsideSettings(Data(userConfig.utf8)))
    }

    @Test func aMissingSettingsObjectGoesAfterSchemaVersion() throws {
        let original = """
            {
              "$schema": "x",
              "schemaVersion": 1,
              "rules": []
            }
            """
        var document = try ConfigDocument(data: Data(original.utf8))
        try document.setValue(.bool(false), at: ["settings", "haptics"])
        #expect(
            text(document.data) == """
                {
                  "$schema": "x",
                  "schemaVersion": 1,
                  "settings": { "haptics": false },
                  "rules": []
                }
                """)
        try document.removeValue(at: ["settings", "haptics"])
        #expect(text(document.data) == original)
    }

    @Test func multiLineObjectsGetOneMemberPerLine() throws {
        let original = """
            {
              "settings": {
                "haptics": true,
                "hud": {
                  "enabled": true
                }
              },
              "rules": []
            }
            """
        var document = try ConfigDocument(data: Data(original.utf8))
        try document.setValue(.bool(true), at: ["settings", "sound"])
        try document.setValue(.string("large"), at: ["settings", "hud", "size"])
        #expect(
            text(document.data) == """
                {
                  "settings": {
                    "haptics": true,
                    "hud": {
                      "enabled": true,
                      "size": "large"
                    },
                    "sound": true
                  },
                  "rules": []
                }
                """)
        try document.removeValue(at: ["settings", "haptics"])
        try document.removeValue(at: ["settings", "sound"])
        #expect(text(document.data).contains("\"settings\": {\n    \"hud\": {"))
        #expect(try ConfigDocument(data: document.data).value(at: ["settings", "hud", "size"]) == .string("large"))
    }

    @Test func aNullSettingsMemberIsReplaced() throws {
        var document = try ConfigDocument(data: Data(#"{"settings": null, "rules": []}"#.utf8))
        try document.setValue(.bool(false), at: ["settings", "sound"])
        #expect(text(document.data) == #"{"settings": { "sound": false }, "rules": []}"#)
    }
}

@Suite struct SettingsEditsTests {
    @Test func aThresholdChangeWritesOnlyThatKey() throws {
        let before = try snapshot()
        let data = try SettingsEdits.update(in: before) { $0.thresholds.swipeMinDistance = 0.2 }
        let after = try EditorSnapshot(data: data)
        #expect(after.config.settings.thresholds.swipeMinDistance == 0.2)
        #expect(after.config.settings.thresholds.tapMaxDuration == Thresholds.defaults.tapMaxDuration)
        #expect(text(data).contains(#""thresholds": { "swipeMinDistance": 0.2 }"#))
        #expect(outsideSettings(data) == outsideSettings(before.data))
        for index in 0..<before.document.ruleCount {
            #expect(after.document.ruleText(at: index) == before.document.ruleText(at: index))
        }
        // No change, no write.
        #expect(try SettingsEdits.update(in: after) { $0.thresholds.swipeMinDistance = 0.2 } == data)
    }

    @Test func everySettingRoundTripsThroughTheFile() throws {
        let before = try snapshot()
        var expected = before.config.settings
        let change: (inout Settings) -> Void = { settings in
            settings.showDockIcon = true
            settings.showMenuBarIcon = false
            settings.hud.enabled = false
            settings.hud.position = .nearCursor
            settings.hud.size = .large
            settings.hud.showDryRun = false
            settings.hud.showErrors = true
            settings.haptics = false
            settings.sound = true
            settings.palmRejection = false
            settings.ignoreAfterTypingMs = 250
            settings.disabledDeviceIDs = [42, 7]
            settings.globalDryRun = true
            settings.logLevel = .debug
            settings.pauseShortcutName = "togglePause"
            settings.thresholds.swipeFireMode = .onLift
            settings.thresholds.slideAcceleration = true
            for setting in SettingsCatalog.thresholds {
                settings.thresholds[keyPath: setting.keyPath] = setting.range.upperBound
            }
        }
        change(&expected)
        let data = try SettingsEdits.update(in: before, change)
        let after = try EditorSnapshot(data: data)
        #expect(after.config.settings == expected)
        #expect(after.loaded.errors.count == before.loaded.errors.count)
        // …and back to the defaults.
        let reset = try EditorSnapshot(data: SettingsEdits.update(in: after) { $0 = Settings() })
        #expect(reset.config.settings == Settings())
        #expect(!text(reset.data).contains("pauseShortcutName"))
    }

    @Test func resettingGestureSettingsRemovesThem() throws {
        let before = try snapshot()
        let changed = try EditorSnapshot(
            data: SettingsEdits.update(in: before) {
                $0.thresholds.tapMaxDuration = 0.3
                $0.palmRejection = false
                $0.haptics = false
            })
        let reset = try EditorSnapshot(data: SettingsEdits.resetGestureSettings(in: changed))
        #expect(reset.config.settings.thresholds == Thresholds.defaults)
        #expect(reset.config.settings.palmRejection)
        #expect(!reset.config.settings.haptics, "Other settings stay")
        #expect(!text(reset.data).contains("thresholds"))
    }

    @Test func unusableValuesAreRefused() throws {
        let before = try snapshot()
        #expect(throws: ConfigDocument.EditError.self) {
            try SettingsEdits.update(in: before) { $0.thresholds.swipeMinDistance = -1 }
        }
        #expect(throws: ConfigDocument.EditError.self) {
            try SettingsEdits.update(in: before) { $0.ignoreAfterTypingMs = 50_000 }
        }
    }

    @Test func theVerboseDefaultConfigIsEditedInPlace() throws {
        let before = try EditorSnapshot(data: StarterPack.data())
        let data = try SettingsEdits.update(in: before) { $0.hud.position = .top }
        let after = try EditorSnapshot(data: data)
        #expect(after.config.settings.hud.position == .top)
        #expect(after.config.rules == before.config.rules)
        let changedLines = zip(text(data).split(separator: "\n"), text(before.data).split(separator: "\n"))
            .filter { $0 != $1 }
        #expect(changedLines.count == 1, "Only the position line changes: \(changedLines)")
    }

    @Test func thresholdCatalogCoversEveryNumericThreshold() throws {
        let numeric = try #require(SettingsEdits.json(Settings()).object?["thresholds"]?.object)
            .filter { if case .number = $0.value { return true } else { return false } }
        #expect(Set(SettingsCatalog.thresholds.map(\.id)) == Set(numeric.keys))
        for setting in SettingsCatalog.thresholds {
            let value = Thresholds.defaults[keyPath: setting.keyPath]
            #expect(setting.range.contains(value), "\(setting.id) default within its range")
            #expect(numeric[setting.id] == .number(value), "\(setting.id) maps to its JSON key")
            #expect(abs(setting.value(fromDisplay: setting.displayValue(value)) - value) < 1e-9)
        }
        let swipe = try #require(SettingsCatalog.threshold("swipeMinDistance"))
        #expect(swipe.displayValue(0.12) == 12)
        #expect(swipe.value(fromDisplay: 20) == 0.2)
        #expect(swipe.value(fromDisplay: 500) == swipe.range.upperBound, "Typed values are clamped")
        #expect(try #require(SettingsCatalog.threshold("settleTime")).format(0.06) == "60 ms")
    }

    @MainActor
    @Test func theModelSavesSettingsWithUndo() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        #expect(model.updateSettings { $0.sound = true })
        undo.endUndoGrouping()
        #expect(try file.read().contains(#""sound": true"#))
        undo.undo()
        #expect(try file.read() == userConfig)
        #expect(!model.updateSettings { $0.thresholds.slideStep = .nan })
        #expect(model.lastError != nil)
    }
}
// swiftlint:enable line_length
