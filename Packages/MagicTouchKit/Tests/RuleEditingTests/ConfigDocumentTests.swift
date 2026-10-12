import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

@Test func snapshotListsValidAndInvalidRulesInFileOrder() throws {
    let snapshot = try snapshot()
    #expect(snapshot.entries.map(\.name) == ["Middle Click", "Close Tab", "Volume Strip", "Future", "Broken"])
    #expect(snapshot.entries.map { $0.rule != nil } == [true, true, true, false, false])
    #expect(snapshot.entries[3].error != nil)
    let safari = try #require(snapshot.config.profiles.first { $0.name == "Safari" })
    #expect(snapshot.entries[1].profileID == safari.id)
    #expect(snapshot.style == .names)
}

/// The round trip the GUI promises (docs/06 §1.2): edit one rule through the editing layer,
/// write, reload — every other rule, `$schema`, settings and zones are untouched byte for byte,
/// and the edited rule keeps its name references and gets no ID.
@Test func editingOneRuleLeavesEverythingElseByteForByte() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Volume Strip"))
    rule.trigger.fingers = 3
    rule.dryRun = true
    let data = try RuleEdits.update(rule, replacing: rule.id, in: before)
    let after = try EditorSnapshot(data: data)

    for index in [0, 1, 3, 4] {
        #expect(after.document.ruleText(at: index) == before.document.ruleText(at: index))
    }
    let output = text(data)
    #expect(output.hasPrefix(String(userConfig.prefix(while: { $0 != "[" }))))  // $schema … "zones":
    #expect(output.contains(#""settings": { "hud": { "enabled": true } }"#))
    #expect(output.contains(#""action": { "type": "teleport", "where": "moon" }"#))

    let edited = try #require(after.document.rules[2].object)
    #expect(edited["id"] == nil)
    #expect(edited["trigger"]?.object?["zone"] == .string("Right Edge"))
    #expect(edited["trigger"]?.object?["zoneID"] == nil)
    #expect(edited["action"] == .object(["type": .string("adjust"), "target": .string("volume")]))
    #expect(edited["dryRun"] == .bool(true))
    #expect(edited["enabled"] == nil)
    let reloaded = try #require(after.rule(named: "Volume Strip"))
    #expect(reloaded.trigger.fingers == 3)
    #expect(reloaded.id == rule.id)
    #expect(after.config.rules.count == before.config.rules.count)
    // The edited rule keeps its multi-line layout and key order.
    let edit = try #require(after.document.ruleText(at: 2))
    #expect(edit.contains("\n"))
    let nameAt = try #require(edit.range(of: "\"name\"")).lowerBound
    let triggerAt = try #require(edit.range(of: "\"trigger\"")).lowerBound
    #expect(nameAt < triggerAt)
}

@Test func untouchedPartsOfAnEditedRuleKeepTheirRawForm() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Close Tab"))
    rule.enabled = false
    let data = try RuleEdits.update(rule, replacing: rule.id, in: before)
    let object = try #require(try EditorSnapshot(data: data).document.rules[1].object)
    #expect(object["action"] == .object(["type": .string("keyShortcut"), "keys": .string("cmd+w")]))
    #expect(object["profile"] == .string("Safari"))
    #expect(object["profileID"] == nil)
    #expect(object["notes"] == .string("keep me"))
    #expect(object["enabled"] == .bool(false))
}

@Test func singleLineRulesStaySingleLine() throws {
    let before = try snapshot()
    let data = try RuleEdits.setEnabled(false, ruleIDs: [StableID.rule("Middle Click")], in: before)
    let after = try EditorSnapshot(data: data)
    let line = try #require(after.document.ruleText(at: 0))
    #expect(!line.contains("\n"))
    #expect(line.hasPrefix(#"{ "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" }"#))
    #expect(line.contains(#""enabled": false"#))
    #expect(after.rule(named: "Middle Click")?.enabled == false)
}

@Test func changedShortcutsAreWrittenAsKeys() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Close Tab"))
    rule.action = .keyShortcut(keyCode: 17, modifiers: [.shift, .cmd], display: "⇧⌘T")
    let data = try RuleEdits.update(rule, replacing: rule.id, in: before)
    let object = try #require(try EditorSnapshot(data: data).document.rules[1].object)
    #expect(object["action"] == .object(["type": .string("keyShortcut"), "keys": .string("cmd+shift+t")]))
}

@Test func renamingFollowsNameDerivedIDsButKeepsExplicitOnes() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Middle Click"))
    rule.name = "Wheel Click"
    let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
    #expect(after.rule(named: "Wheel Click")?.id == StableID.rule("Wheel Click"))
    #expect(after.document.rules[0].object?["id"] == nil)

    let verbose = try EditorSnapshot(data: StarterPack.data())
    var starter = try #require(verbose.rule(named: "Middle Click"))
    let id = starter.id
    starter.name = "Wheel Click"
    let renamed = try EditorSnapshot(data: RuleEdits.update(starter, replacing: id, in: verbose))
    #expect(renamed.rule(named: "Wheel Click")?.id == id)
}

@Test func duplicateNamesAndEmptyNamesAreRefused() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Middle Click"))
    rule.name = "close tab"
    #expect(throws: ConfigDocument.EditError.self) { try RuleEdits.update(rule, replacing: rule.id, in: before) }
    rule.name = "  "
    #expect(throws: ConfigDocument.EditError.self) { try RuleEdits.update(rule, replacing: rule.id, in: before) }
}

@Test func newRulesUseTheFileStyle() throws {
    let before = try snapshot()
    let safari = try #require(before.config.profiles.first { $0.name == "Safari" })
    let knob = try #require(before.config.zones.first { $0.name == "Knob" })
    let rule = Rule(
        name: "Back", dryRun: true, profileID: safari.id,
        trigger: Trigger(fingers: 2, zoneID: knob.id, gesture: .tipTap(side: .left)),
        action: .mouseClick(button: .back, count: 1, modifiers: []))
    let result = try RuleEdits.insert(rule, in: before)
    let after = try EditorSnapshot(data: result.data)
    #expect(after.entries.map(\.name) == ["Middle Click", "Close Tab", "Back", "Volume Strip", "Future", "Broken"])
    let object = try #require(after.document.rules[2].object)
    #expect(object["id"] == nil)
    #expect(object["profile"] == .string("Safari"))
    #expect(object["dryRun"] == .bool(true))
    #expect(object["trigger"]?.object?["zone"] == .string("Knob"))
    #expect(object["action"] == .object(["type": .string("mouseClick"), "button": .string("back")]))
    #expect(result.id == StableID.rule("Back"))
    #expect(after.rule(named: "Back")?.trigger.gesture == .tipTap(side: .left))

    // The verbose default config gets IDs and zoneIDs.
    let verbose = try EditorSnapshot(data: StarterPack.data())
    let right = try #require(verbose.config.zones.first { $0.builtInPreset == .rightEdge })
    let new = Rule(
        name: "Knock", profileID: StableID.profile("Default"),
        trigger: Trigger(fingers: 3, zoneID: right.id, gesture: .doubleTap))
    let inserted = try EditorSnapshot(data: RuleEdits.insert(new, in: verbose).data)
    let written = try #require(inserted.document.rules.last?.object)
    #expect(written["id"] == .string(new.id.uuidString))
    #expect(written["trigger"]?.object?["zoneID"] == .string(right.id.uuidString))
}

@Test func deleteDuplicateAndMoveKeepOtherRulesIntact() throws {
    let before = try snapshot()
    let deleted = try EditorSnapshot(
        data: RuleEdits.delete([.invalid(4), .rule(StableID.rule("Close Tab"))], in: before))
    #expect(deleted.entries.map(\.name) == ["Middle Click", "Volume Strip", "Future"])
    #expect(deleted.document.ruleText(at: 1) == before.document.ruleText(at: 2))

    let duplicated = try RuleEdits.duplicate(ruleIDs: [StableID.rule("Middle Click")], in: before)
    let copy = try EditorSnapshot(data: duplicated.data)
    #expect(copy.entries.map(\.name).prefix(2) == ["Middle Click", "Middle Click copy"])
    #expect(duplicated.ids == [StableID.rule("Middle Click copy")])

    let safari = try #require(before.config.profiles.first { $0.name == "Safari" })
    let moved = try EditorSnapshot(
        data: RuleEdits.move(ruleIDs: [StableID.rule("Middle Click")], toProfile: safari.id, in: before))
    #expect(moved.rule(named: "Middle Click")?.profileID == safari.id)
    #expect(moved.document.rules[0].object?["profile"] == .string("Safari"))

    let emptied = try EditorSnapshot(data: RuleEdits.delete(Set(before.entries.map(\.id)), in: before))
    #expect(emptied.entries.isEmpty)
    #expect(text(emptied.data).contains(#""rules": []"#))
}

@Test func reorderingUsesTheProfilesSlots() throws {
    // Rows at file slots 0, 2, 3 (one profile); move the last to the top.
    #expect(RuleEdits.reorderedSlots([0, 2, 3], from: [2], to: 0, total: 5) == [3, 1, 0, 2, 4])
    #expect(RuleEdits.reorderedSlots([0, 1, 2], from: [0], to: 3, total: 3) == [1, 2, 0])
    #expect(RuleEdits.reorderedSlots([0, 1, 2], from: [1], to: 1, total: 3) == [0, 1, 2])

    let before = try snapshot()
    let rows = before.entries.filter { $0.profileID != before.entries[1].profileID }.map(\.id)
    let data = try RuleEdits.reorder(rows: rows, from: [0], to: rows.count, in: before)
    let after = try EditorSnapshot(data: data)
    #expect(after.entries.map(\.name) == ["Volume Strip", "Close Tab", "Future", "Broken", "Middle Click"])
    #expect(after.document.ruleText(at: 4) == before.document.ruleText(at: 0))
}

@Test func rulesAndZonesArraysAreAddedWhenMissing() throws {
    let empty = try snapshot(#"{"schemaVersion": 1}"#)
    let data = try RuleEdits.addStarterPack(system: [], in: empty)
    let after = try EditorSnapshot(data: data)
    #expect(after.entries.count == StarterPack.config().rules.count)
    #expect(after.loaded.errors.isEmpty)
    #expect(after.document.rules.allSatisfy { $0.object?["id"] == nil })
    #expect(after.rule(named: "Volume Strip")?.trigger.zoneID == StableID.zone("Right Edge"))

    let zoned = try EditorSnapshot(
        data: ZoneEdits.create(name: "Pad Center", rect: NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), in: after)
            .data)
    #expect(zoned.config.zones.contains { $0.name == "Pad Center" && $0.rect.width == 0.4 })
    #expect(zoned.loaded.errors.isEmpty)
    #expect(throws: ConfigDocument.EditError.self) {
        try ZoneEdits.create(name: "Tiny", rect: NormRect(x: 0, y: 0, width: 0.01, height: 0.5), in: after)
    }
}

@Test func presetZonesDeclaredByKeyCanBeEditedNumerically() throws {
    let before = try snapshot()
    let data = try ZoneEdits.update(
        StableID.zone("Right Edge"), ZoneChange(rect: NormRect(x: 0.85, y: 0, width: 0.15, height: 1)), in: before)
    let after = try EditorSnapshot(data: data)
    let zone = try #require(after.config.zones.first { $0.builtInPreset == .rightEdge })
    #expect(zone.rect.x == 0.85)
    #expect(after.config.zones.filter { $0.builtInPreset == .rightEdge }.count == 1)
    #expect(after.rule(named: "Volume Strip")?.trigger.zoneID == zone.id)
}

@Test func theParserKeepsKeyOrderAndRanges() throws {
    let source = Array(#"{"b": [1, 2.5, "x\"y"], "a": {"z": null, "y": true}}"#.utf8)
    let parsed = try SourceJSONParser.parse(source)
    #expect(parsed.members?.map(\.key) == ["b", "a"])
    let array = try #require(parsed["b"])
    #expect((String(bytes: source[array.range], encoding: .utf8) ?? "") == #"[1, 2.5, "x\"y"]"#)
    #expect(array.value == .array([.number(1), .number(2.5), .string("x\"y")]))
    #expect(throws: SourceJSONError.self) { try SourceJSONParser.parse(Array(#"{"a": }"#.utf8)) }
    #expect(throws: SourceJSONError.self) { try SourceJSONParser.parse(Array("[1, 2] x".utf8)) }
}
