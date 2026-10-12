// swiftlint:disable line_length
import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

/// A file with a custom zone, a profile, a script and a sequence with a shell step.
private let sourceConfig = """
    {
      "schemaVersion": 1,
      "zones": [{ "name": "Knob", "rect": { "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2 }, "color": "#FF0000" }],
      "profiles": [{ "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } }],
      "rules": [
        { "id": "11111111-1111-1111-1111-111111111111", "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" }, "action": "none" },
        { "name": "Knob Tap", "trigger": { "fingers": 2, "zone": "Knob", "gesture": "doubleTap" },
          "action": { "type": "appleScript", "source": "beep" } },
        { "name": "Strip", "profile": "Safari", "trigger": { "fingers": 3, "zone": "Right Edge", "gesture": { "type": "swipe", "direction": "up" } },
          "action": { "type": "sequence", "steps": [{ "type": "shell", "command": "touch /tmp/x" }, "none"] } }
      ]
    }

    """

@Suite struct RuleTransferTests {
    @Test func exportIncludesTheZonesAndProfilesTheRulesUse() throws {
        let source = try snapshot(sourceConfig)
        let data = try RuleTransfer.export(from: source)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["kind"] as? String == "ruleExport")
        let zones = try #require(object["zones"] as? [[String: Any]])
        #expect(Set(zones.compactMap { $0["name"] as? String }) == ["Knob", "Right Edge"])
        #expect(zones.allSatisfy { $0["id"] != nil }, "Zones keep their IDs")
        let profiles = try #require(object["profiles"] as? [[String: Any]])
        #expect(profiles.compactMap { $0["name"] as? String } == ["Safari"])
        let rules = try #require(object["rules"] as? [[String: Any]])
        #expect(rules.count == 3)
        #expect(rules[0]["id"] as? String == "11111111-1111-1111-1111-111111111111", "Rule IDs are kept")
        #expect(rules[2]["profile"] as? String == "Safari")
        // A selection exports only those rules and what they use.
        let one = try RuleTransfer.export([StableID.rule("Knob Tap")], from: source)
        let preview = try RuleTransfer.preview(one)
        #expect(preview.rules.map(\.name) == ["Knob Tap"])
        #expect(preview.config.profiles.map(\.name) == ["Default"])
        #expect(throws: ConfigDocument.EditError.self) { try RuleTransfer.export([UUID()], from: source) }
    }

    @Test func previewFindsEveryScript() throws {
        let preview = try RuleTransfer.preview(try RuleTransfer.export(from: snapshot(sourceConfig)))
        #expect(preview.scripts.map(\.kind) == ["AppleScript", "Shell"])
        #expect(preview.scripts.map(\.source) == ["beep", "touch /tmp/x"])
        #expect(preview.scripts.map(\.ruleName) == ["Knob Tap", "Strip"])
        #expect(preview.skipped.isEmpty)
    }

    @Test func roundTripIntoAnEmptyFile() throws {
        let exported = try RuleTransfer.export(from: snapshot(sourceConfig))
        let target = try snapshot(#"{"schemaVersion": 1, "rules": []}"#)
        let result = try RuleTransfer.importRules(exported, mode: .add, into: target)
        #expect(result.names == ["Middle Click", "Knob Tap", "Strip"])
        let after = try EditorSnapshot(data: result.data)
        #expect(after.loaded.errors.isEmpty, "\(after.loaded.errors)")
        let original = try snapshot(sourceConfig)
        for rule in original.config.rules {
            let imported = try #require(after.rule(named: rule.name))
            #expect(imported.trigger.gesture == rule.trigger.gesture)
            #expect(imported.action == rule.action)
            #expect(
                RulePresentation.zoneName(imported.trigger.zoneID, zones: after.config.zones)
                    == RulePresentation.zoneName(rule.trigger.zoneID, zones: original.config.zones))
        }
        #expect(after.config.profiles.map(\.name) == ["Default", "Safari"])
        #expect(after.rule(named: "Strip")?.profileID == after.config.profiles.last?.id)
    }

    @Test func clashingNamesAndIDsAreRemappedAndZonesMerged() throws {
        let exported = try RuleTransfer.export(from: snapshot(sourceConfig))
        // The target has the same rule ID, the same zone, and a Safari profile.
        let first = try RuleTransfer.importRules(exported, mode: .add, into: snapshot(sourceConfig))
        let after = try EditorSnapshot(data: first.data)
        #expect(first.names == ["Middle Click 2", "Knob Tap 2", "Strip 2"])
        #expect(after.loaded.errors.isEmpty, "\(after.loaded.errors)")
        #expect(after.config.zones.filter { $0.name.hasPrefix("Knob") }.count == 1, "Same name and rect: merged")
        #expect(after.config.profiles.count == 2, "Same profile name: merged")
        let copy = try #require(after.rule(named: "Middle Click 2"))
        #expect(copy.id != UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(Set(after.config.rules.map(\.id)).count == after.config.rules.count, "IDs are unique")
        #expect(after.rule(named: "Knob Tap 2")?.trigger.zoneID == after.rule(named: "Knob Tap")?.trigger.zoneID)
        // A zone with the same name but another rectangle is renamed.
        let moved = sourceConfig.replacingOccurrences(of: #""x": 0.4, "y": 0.4"#, with: #""x": 0.1, "y": 0.1"#)
        let second = try EditorSnapshot(
            data: RuleTransfer.importRules(exported, mode: .add, into: snapshot(moved)).data)
        let knob2 = try #require(second.config.zones.first { $0.name == "Knob 2" })
        #expect(knob2.rect == NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))
        #expect(second.rule(named: "Knob Tap 2")?.trigger.zoneID == knob2.id)
        #expect(text(second.data).contains(#""zone": "Knob 2""#))
    }

    @Test func replaceAllKeepsZonesAndProfiles() throws {
        let exported = try RuleTransfer.export([StableID.rule("Knob Tap")], from: snapshot(sourceConfig))
        let result = try RuleTransfer.importRules(exported, mode: .replaceAll, into: snapshot(userConfig))
        let after = try EditorSnapshot(data: result.data)
        #expect(after.entries.map(\.name) == ["Knob Tap"])
        #expect(after.config.profiles.contains { $0.name == "Safari" })
        #expect(after.config.zones.filter { $0.name == "Knob" }.count == 1)
    }

    @Test func theVerboseConfigGetsIDs() throws {
        let exported = try RuleTransfer.export(from: snapshot(sourceConfig))
        let verbose = try EditorSnapshot(data: StarterPack.data())
        let after = try EditorSnapshot(data: RuleTransfer.importRules(exported, mode: .add, into: verbose).data)
        #expect(after.loaded.errors.isEmpty, "\(after.loaded.errors)")
        let raw = after.document.rules.compactMap(\.object).filter { $0["name"] == .string("Knob Tap") }
        #expect(raw.first?["id"] != nil)
        #expect(after.document.zones.compactMap(\.object).last?["id"] != nil)
    }

    @Test func otherFilesAreRefused() throws {
        #expect(throws: ConfigDocument.EditError.self) { try RuleTransfer.preview(Data("nope".utf8)) }
        #expect(throws: ConfigDocument.EditError.self) {
            try RuleTransfer.preview(Data(#"{"kind": "recording", "rules": []}"#.utf8))
        }
        #expect(throws: ConfigDocument.EditError.self) { try RuleTransfer.preview(Data(#"{"zones": []}"#.utf8)) }
        // A whole config.json imports too.
        let whole = try RuleTransfer.preview(Data(userConfig.utf8))
        #expect(whole.rules.map(\.name) == ["Middle Click", "Close Tab", "Volume Strip"])
        #expect(whole.skipped.map(\.name) == ["Future", "Broken"], "Rules that don't load are not imported")
        let empty = Data(#"{"kind": "ruleExport", "rules": []}"#.utf8)
        #expect(throws: ConfigDocument.EditError.self) {
            try RuleTransfer.importRules(empty, mode: .add, into: snapshot())
        }
    }

    @MainActor
    @Test func theModelImportsAndSelectsTheRules() throws {
        let file = try TemporaryConfig()
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let exported = try RuleTransfer.export(from: snapshot(sourceConfig))
        let names = try #require(model.importRules(exported, mode: .add))
        #expect(names.contains("Knob Tap"))
        #expect(model.selection.count == names.count)
        #expect(try file.read().contains("Knob Tap"))
    }
}
// swiftlint:enable line_length
