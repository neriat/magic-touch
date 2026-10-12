// swiftlint:disable line_length
import ConfigModel
import ConfigStore
import Foundation
import MagicTouchRuntime
import Testing
import TouchScript

@testable import RuleEditing

/// The text of `config.json` outside its `"zones"` array.
private func outsideZones(_ data: Data) -> String {
    let string = text(data)
    guard let start = string.range(of: "\"zones\": [")?.lowerBound,
        let end = string.range(of: "\n  ],", range: start..<string.endIndex)?.upperBound
    else { return string }
    return String(string[..<start]) + String(string[end...])
}

@Suite struct ZoneEditsTests {
    @Test func creatingAZoneAppendsItAndLeavesTheRestByteForByte() throws {
        let before = try snapshot()
        let result = try ZoneEdits.create(rect: NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.25), in: before)
        #expect(result.name == "Zone 1")
        let after = try EditorSnapshot(data: result.data)
        let zone = try #require(after.config.zones.first { $0.name == "Zone 1" })
        #expect(zone.rect == NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.25))
        #expect(zone.builtInPreset == nil)
        #expect(zone.color == ZoneEdits.nextColor(in: before.config))
        #expect(after.loaded.errors.count == before.loaded.errors.count)
        // The two declared zones keep their text; only the new element is added.
        let written = text(result.data)
        #expect(
            written.contains(
                #"""
                    "rightEdge",
                    { "name": "Knob", "rect": { "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2 }, "color": "#FF0000" },
                    { "name": "Zone 1", "rect": { "x": 0.1, "y": 0.2, "width": 0.3, "height": 0.25 }, "color": "#0A84FF" }
                """#))
        #expect(outsideZones(result.data) == outsideZones(before.data))
        for index in 0..<before.document.ruleCount {
            #expect(after.document.ruleText(at: index) == before.document.ruleText(at: index))
        }
        // The next one gets the next name and color.
        let second = try ZoneEdits.create(rect: ZoneEdits.defaultRect, in: after)
        #expect(second.name == "Zone 2")
        #expect(ZoneEdits.nextColor(in: after.config) != zone.color)
    }

    @Test func aZonesArrayIsAddedWhenTheFileHasNone() throws {
        let before = try snapshot(#"{"schemaVersion": 1, "rules": []}"#)
        let after = try EditorSnapshot(
            data: ZoneEdits.create(name: "Pad", rect: ZoneEdits.defaultRect, in: before).data)
        #expect(after.config.zones.map(\.name) == ["Pad"])
        #expect(after.loaded.errors.isEmpty)
        let preset = try EditorSnapshot(data: ZoneEdits.addPreset(.bottomEdge, in: before))
        #expect(text(preset.data).contains(#""zones": ["bottomEdge"]"#) || text(preset.data).contains("\"bottomEdge\""))
        #expect(preset.config.zones.first?.builtInPreset == .bottomEdge)
    }

    @Test func movingAZoneRewritesOnlyItsRect() throws {
        let before = try snapshot()
        let knob = try #require(before.config.zones.first { $0.name == "Knob" })
        let data = try ZoneEdits.update(
            knob.id, ZoneChange(rect: NormRect(x: 0.05, y: 0.1, width: 0.2, height: 0.3)), in: before)
        #expect(
            text(data).contains(
                ##"{ "name": "Knob", "rect": { "x": 0.05, "y": 0.1, "width": 0.2, "height": 0.3 }, "color": "#FF0000" }"##
            ))
        #expect(outsideZones(data) == outsideZones(before.data))
        let after = try EditorSnapshot(data: data)
        #expect(after.config.zones.first { $0.id == knob.id }?.rect.x == 0.05)
        // An unchanged edit writes nothing new.
        #expect(try ZoneEdits.update(knob.id, ZoneChange(rect: knob.rect), in: before) == before.data)
    }

    @Test func renamingACustomZoneUpdatesTheRulesThatNameIt() throws {
        let before = try snapshot()
        let knob = try #require(before.config.zones.first { $0.name == "Knob" })
        let data = try ZoneEdits.update(knob.id, ZoneChange(name: "Dial", color: "#00ff00"), in: before)
        let after = try EditorSnapshot(data: data)
        let dial = try #require(after.config.zones.first { $0.name == "Dial" })
        #expect(dial.color.hex == "#00FF00")
        #expect(dial.rect == knob.rect)
        // "Future" does not load (unknown action type) but still follows the rename.
        let future = try #require(after.document.ruleText(at: 3))
        #expect(future.contains(#""zone": "Dial""#))
        #expect(!text(data).contains("Knob"))
        for index in [0, 1, 2, 4] {
            #expect(after.document.ruleText(at: index) == before.document.ruleText(at: index))
        }
    }

    @Test func renamingAPresetKeepsItAPresetAndMovesItsRules() throws {
        let before = try snapshot()
        let rightEdge = try #require(before.config.zones.first { $0.builtInPreset == .rightEdge })
        let data = try ZoneEdits.update(rightEdge.id, ZoneChange(name: "Volume"), in: before)
        let after = try EditorSnapshot(data: data)
        let volume = try #require(after.config.zones.first { $0.name == "Volume" })
        #expect(volume.builtInPreset == .rightEdge)
        #expect(volume.rect == ZonePreset.rightEdge.rect)
        #expect(text(data).contains(#"{ "name": "Volume", "builtInPreset": "rightEdge" }"#))
        #expect(after.rule(named: "Volume Strip")?.trigger.zoneID == volume.id)
        #expect(after.document.ruleText(at: 2)?.contains(#""zone": "Volume""#) == true)
        #expect(after.loaded.errors.count == before.loaded.errors.count)
        // Reset puts the rectangle back and keeps the name.
        let moved = try EditorSnapshot(
            data: ZoneEdits.update(
                volume.id, ZoneChange(rect: NormRect(x: 0.9, y: 0, width: 0.1, height: 1)), in: after))
        let reset = try EditorSnapshot(data: ZoneEdits.resetPreset(volume.id, in: moved))
        #expect(reset.config.zones.first { $0.name == "Volume" }?.rect == ZonePreset.rightEdge.rect)
        #expect(throws: ConfigDocument.EditError.self) {
            try ZoneEdits.resetPreset(try #require(after.config.zones.first { $0.name == "Knob" }).id, in: after)
        }
    }

    @Test func aPresetOnlyNamedByRulesIsDeclaredWhenEdited() throws {
        let before = try snapshot()
        let top = try #require(before.config.zones.first { $0.builtInPreset == .topEdge })
        #expect(!ZoneEdits.isDeclared(top.id, in: before))
        let data = try ZoneEdits.update(
            top.id, ZoneChange(rect: NormRect(x: 0, y: 0.85, width: 1, height: 0.15)), in: before)
        let after = try EditorSnapshot(data: data)
        let declared = try #require(after.config.zones.first { $0.builtInPreset == .topEdge })
        #expect(ZoneEdits.isDeclared(declared.id, in: after))
        #expect(declared.rect.y == 0.85)
        #expect(after.rule(named: "Close Tab")?.trigger.zoneID == declared.id)
    }

    @Test func renamingFollowsNameDerivedZoneIDs() throws {
        let knobID = StableID.zone("Knob")
        let fixed = UUID()
        let config = """
            {
              "schemaVersion": 1,
              "zones": [
                { "name": "Knob", "rect": { "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2 }, "color": "#FF0000" },
                { "id": "\(fixed.uuidString)", "name": "Strip", "rect": { "x": 0, "y": 0, "width": 0.1, "height": 1 }, "color": "#00FF00" }
              ],
              "rules": [
                { "name": "A", "trigger": { "fingers": 3, "zoneID": "\(knobID.uuidString)", "gesture": "tap" }, "action": "none" },
                { "name": "B", "trigger": { "fingers": 3, "zoneID": "\(fixed.uuidString)", "gesture": "tap" }, "action": "none" }
              ]
            }
            """
        let before = try snapshot(config)
        let renamed = try EditorSnapshot(data: ZoneEdits.update(knobID, ZoneChange(name: "Dial"), in: before))
        #expect(renamed.rule(named: "A")?.trigger.zoneID == StableID.zone("Dial"))
        #expect(renamed.loaded.errors.isEmpty)
        // A zone with its own "id" keeps it, and its rules are untouched.
        let strip = try EditorSnapshot(data: ZoneEdits.update(fixed, ZoneChange(name: "Side"), in: renamed))
        #expect(strip.config.zones.first { $0.name == "Side" }?.id == fixed)
        #expect(strip.document.ruleText(at: 1) == renamed.document.ruleText(at: 1))
    }

    @Test(arguments: [
        ZoneChange(name: "  "), ZoneChange(name: "Whole Pad"), ZoneChange(name: "knob"), ZoneChange(name: "Top Edge"),
        ZoneChange(name: "leftEdge"), ZoneChange(rect: NormRect(x: 0.5, y: 0.5, width: 0.04, height: 0.3)),
        ZoneChange(rect: NormRect(x: 0.9, y: 0, width: 0.2, height: 1)),
        ZoneChange(rect: NormRect(x: -0.1, y: 0, width: 0.2, height: 1)), ZoneChange(color: "red"),
    ])
    func invalidZoneEditsAreRefused(_ change: ZoneChange) throws {
        let before = try snapshot()
        let rightEdge = try #require(before.config.zones.first { $0.builtInPreset == .rightEdge })
        #expect(throws: ConfigDocument.EditError.self) {
            try ZoneEdits.update(rightEdge.id, change, in: before)
        }
    }

    @Test func newZonesCannotTakeAPresetsOrAnotherZonesName() throws {
        let before = try snapshot()
        for name in ["Knob", "Center", "bottomLeft", "wholepad"] {
            #expect(throws: ConfigDocument.EditError.self, "\(name)") {
                try ZoneEdits.create(name: name, rect: ZoneEdits.defaultRect, in: before)
            }
        }
        // A preset can be renamed back to its own name.
        let rightEdge = try #require(before.config.zones.first { $0.builtInPreset == .rightEdge })
        #expect(try ZoneEdits.validatedName("right edge", for: rightEdge, in: before.config) == "right edge")
        #expect(throws: ConfigDocument.EditError.self) { try ZoneEdits.addPreset(.rightEdge, in: before) }
    }

    @Test func deletingAnUnusedZoneRemovesOnlyItsEntry() throws {
        let config = userConfig.replacingOccurrences(of: #""zone": "Knob", "#, with: "")
        let before = try snapshot(config)
        let knob = try #require(before.config.zones.first { $0.name == "Knob" })
        #expect(ZoneEdits.rules(using: knob.id, in: before).isEmpty)
        let data = try ZoneEdits.delete(knob.id, reassign: .refuse, in: before)
        #expect(text(data).contains(#""zones": [\#n    "rightEdge"\#n  ],"#))
        #expect(outsideZones(data) == outsideZones(before.data))
    }

    @Test func deletingAUsedZoneIsRefusedOrReassignsItsRules() throws {
        let before = try snapshot()
        let rightEdge = try #require(before.config.zones.first { $0.builtInPreset == .rightEdge })
        #expect(ZoneEdits.rules(using: rightEdge.id, in: before).map(\.name) == ["Volume Strip"])
        #expect(throws: ConfigDocument.EditError.self) {
            try ZoneEdits.delete(rightEdge.id, reassign: .refuse, in: before)
        }
        // To the whole pad: the rule loses its zone, and the preset is gone from the file.
        let whole = try EditorSnapshot(data: ZoneEdits.delete(rightEdge.id, reassign: .wholePad, in: before))
        #expect(whole.rule(named: "Volume Strip")?.trigger.zoneID == nil)
        #expect(!whole.config.zones.contains { $0.builtInPreset == .rightEdge })
        #expect(whole.document.ruleText(at: 0) == before.document.ruleText(at: 0))
        #expect(whole.document.ruleText(at: 2)?.contains("zone") == false)
        // To another zone.
        let knob = try #require(before.config.zones.first { $0.name == "Knob" })
        let moved = try EditorSnapshot(data: ZoneEdits.delete(rightEdge.id, reassign: .zone(knob.id), in: before))
        #expect(moved.rule(named: "Volume Strip")?.trigger.zoneID == knob.id)
        #expect(moved.document.ruleText(at: 2)?.contains(#""zone": "Knob""#) == true)
        #expect(throws: ConfigDocument.EditError.self) {
            try ZoneEdits.delete(rightEdge.id, reassign: .zone(rightEdge.id), in: before)
        }
    }

    @Test func deletingAZoneReferencedByIDKeepsTheIDStyle() throws {
        let strip = UUID()
        let config = """
            {
              "schemaVersion": 1,
              "zones": [
                { "id": "\(strip.uuidString)", "name": "Strip", "rect": { "x": 0, "y": 0, "width": 0.1, "height": 1 }, "color": "#00FF00" },
                { "id": "\(UUID().uuidString)", "name": "Other", "rect": { "x": 0.5, "y": 0, "width": 0.1, "height": 1 }, "color": "#00FF00" }
              ],
              "rules": [
                { "name": "A", "trigger": { "fingers": 3, "zoneID": "\(strip.uuidString)", "gesture": "tap" }, "action": "none" }
              ]
            }
            """
        let before = try snapshot(config)
        let whole = try EditorSnapshot(data: ZoneEdits.delete(strip, reassign: .wholePad, in: before))
        #expect(whole.document.ruleText(at: 0)?.contains(#""zoneID": null"#) == true)
        let other = try #require(before.config.zones.first { $0.name == "Other" })
        let moved = try EditorSnapshot(data: ZoneEdits.delete(strip, reassign: .zone(other.id), in: before))
        #expect(moved.rule(named: "A")?.trigger.zoneID == other.id)
        #expect(moved.document.ruleText(at: 0)?.contains(other.id.uuidString) == true)
        // New zones in a file with IDs get one too.
        let created = try ZoneEdits.create(rect: ZoneEdits.defaultRect, in: before)
        #expect(try EditorSnapshot(data: created.data).document.zones.last?.object?["id"] != nil)
    }
}

@MainActor
@Suite struct ZoneModelTests {
    @Test func zoneEditsAreSavedWithUndoAndRedo() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        let zone = try #require(model.createZone(rect: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)))
        undo.endUndoGrouping()
        #expect(zone.name == "Zone 1")
        undo.beginUndoGrouping()
        let renamed = try #require(model.updateZone(zone.id, ZoneChange(name: "Pad Corner")))
        undo.endUndoGrouping()
        #expect(renamed.name == "Pad Corner")
        #expect(model.zone(named: "pad corner")?.id == renamed.id)
        undo.undo()
        #expect(model.zone(named: "Zone 1") != nil)
        undo.undo()
        #expect(try file.read() == userConfig)
        undo.redo()
        #expect(model.zone(named: "Zone 1") != nil)
    }

    @Test func refusedZoneEditsAreNotWritten() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let knob = try #require(model.zone(named: "Knob"))
        #expect(model.updateZone(knob.id, ZoneChange(rect: NormRect(x: 0, y: 0, width: 0.01, height: 0.01))) == nil)
        #expect(model.lastError?.contains("5% × 5%") == true)
        #expect(model.updateZone(knob.id, ZoneChange(name: "Right Edge")) == nil)
        let rightEdge = try #require(model.zone(named: "Right Edge"))
        #expect(model.deleteZone(rightEdge.id, reassign: .refuse) == false)
        #expect(model.lastError?.contains("Volume Strip") == true)
        #expect(try file.read() == userConfig)
        #expect(model.deleteZone(rightEdge.id, reassign: .wholePad))
        #expect(model.zone(named: "Right Edge") == nil)
        #expect(model.addPreset(.rightEdge)?.rect == ZonePreset.rightEdge.rect)
    }

    @Test func externalEditsToZonesShowUpOnRefresh() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let external = userConfig.replacingOccurrences(of: #""x": 0.4, "y": 0.4"#, with: #""x": 0.6, "y": 0.1"#)
        try Data(external.utf8).write(to: file.url)
        model.refresh()
        #expect(model.zone(named: "Knob")?.rect.x == 0.6)
        // The next edit starts from the hand-edited file.
        let knob = try #require(model.zone(named: "Knob"))
        model.updateZone(knob.id, ZoneChange(color: "#123456"))
        #expect(try file.read().contains(#""x": 0.6, "y": 0.1"#))
    }

    @Test func drawingAZoneOnARuleCreatesAndAssignsItInOneEdit() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let ruleID = try #require(model.newRule())
        let rule = try #require(model.selectedRule)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        let zone = try #require(
            model.createZone(
                rect: NormRect(x: 0.6, y: 0.6, width: 0.3, height: 0.3), assigningTo: rule, replacing: ruleID))
        undo.endUndoGrouping()
        let updated = try #require(model.selectedRule)
        #expect(updated.trigger.zoneID == zone.id)
        #expect(updated.name == "3-finger double-tap on \(zone.name) → Nothing")
        #expect(try file.read().contains(#""zone": "\#(zone.name)""#))
        undo.undo()
        #expect(model.zone(named: zone.name) == nil)
    }
}

/// The engine sees zone edits: a rule recognizes in the zone's new rectangle and not in the old.
@MainActor
@Suite struct ZoneEngineTests {
    private let config = """
        {
          "schemaVersion": 1,
          "zones": [{ "name": "Knob", "rect": { "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2 }, "color": "#FF0000" }],
          "rules": [
            { "name": "Knob Tap", "trigger": { "fingers": 3, "zone": "Knob", "gesture": "tap" }, "action": "none" }
          ]
        }
        """

    @Test func ruleTesterUsesTheEditedRect() async throws {
        let file = try TemporaryConfig(config)
        defer { file.cleanUp() }
        let store = ConfigStore(url: file.url)
        store.load()
        let model = RuleEditorModel(store: store)
        let ruleID = StableID.rule("Knob Tap")
        let before = try #require(model.snapshot)
        #expect(await RuleTester.test(ruleID: ruleID, in: before).succeeded)

        let knob = try #require(model.zone(named: "Knob"))
        model.updateZone(knob.id, ZoneChange(rect: NormRect(x: 0, y: 0, width: 0.3, height: 0.3)))
        // The store reloaded the saved file; test against what the runtime now runs.
        let reloaded = try EditorSnapshot(data: Data(contentsOf: store.url))
        #expect(store.snapshot?.config.zones.first?.rect.width == 0.3)
        let atNewRect = await RuleTester.test(ruleID: ruleID, in: reloaded)
        #expect(atNewRect.succeeded, "\(atNewRect.message)")
        let atOldRect = await RuleTester.test(ruleID: ruleID, in: reloaded, start: (0.5, 0.5))
        #expect(!atOldRect.succeeded, "\(atOldRect.message)")
        let oldBefore = await RuleTester.test(ruleID: ruleID, in: before, start: (0.15, 0.15))
        #expect(!oldBefore.succeeded, "the new spot was outside the zone before the edit")
    }

    @Test func aRunningRuntimePicksUpTheEditAtOnce() async throws {
        let file = try TemporaryConfig(config)
        defer { file.cleanUp() }
        var options = MagicTouchRuntime.Options(
            configURL: file.url, source: .manual, allowsConfigWrites: true, frontmostOverride: "com.example.test",
            emitsEngineOutputs: true)
        options.systemGestures = { [] }
        let runtime = MagicTouchRuntime(options: options)
        var fired: [String] = []
        runtime.onEvent = { event in
            if case .engine(.gesture(let gesture)) = event { fired.append(gesture.ruleName) }
        }
        await runtime.start()
        defer { runtime.stop() }
        await runtime.setDeviceTraits([1: TouchScript.Device.builtIn16.traits])
        let tap = GesturePhrase(fingers: 3, motion: .tap)

        // The editor shares the runtime's store, as in the app.
        let model = RuleEditorModel(store: runtime.config)
        let knob = try #require(model.zone(named: "Knob"))
        #expect(model.updateZone(knob.id, ZoneChange(rect: NormRect(x: 0, y: 0, width: 0.3, height: 0.3))) != nil)
        try await Task.sleep(for: .milliseconds(100))

        await runtime.play(tap.script(start: (0.5, 0.5)).frames())
        #expect(fired.isEmpty, "the old rectangle no longer matches")
        // Later than the first gesture on the runtime's clock.
        let later = tap.script(start: (0.15, 0.15)).frames().map { frame in
            var frame = frame
            frame.timestamp += 10
            return frame
        }
        await runtime.play(later)
        #expect(fired == ["Knob Tap"])
    }
}
// swiftlint:enable line_length
