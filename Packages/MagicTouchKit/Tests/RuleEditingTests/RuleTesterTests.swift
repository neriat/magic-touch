import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

private let testConfig = """
    {
      "schemaVersion": 1,
      "profiles": [{ "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } }],
      "rules": [
        { "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" },
          "action": { "type": "mouseClick", "button": "middle" } },
        { "name": "Shadow", "enabled": false, "trigger": { "fingers": 3, "gesture": "tap" }, "action": "none" },
        { "name": "Volume Strip", "trigger": { "fingers": 2, "zone": "Right Edge",
          "gesture": { "type": "slide", "axis": "vertical" } }, "action": { "type": "adjust", "target": "volume" } },
        { "name": "Close Tab", "profile": "Safari", "trigger": { "fingers": 3, "zone": "Top Edge",
          "gesture": { "type": "swipe", "direction": "down" } }, "action": { "type": "keyShortcut", "keys": "cmd+w" } },
        { "name": "Back", "trigger": { "fingers": 2, "gesture": { "type": "tipTap", "side": "left" } },
          "action": { "type": "mouseClick", "button": "back" } },
        { "name": "Zoom", "trigger": { "fingers": 2, "gesture": { "type": "pinch", "direction": "out" } },
          "action": "none" },
        { "name": "Hold", "trigger": { "fingers": 4, "gesture": "longPress" }, "action": "none" }
      ]
    }
    """

@MainActor
@Suite struct RuleTesterTests {
    let snapshot: EditorSnapshot

    init() throws {
        snapshot = try EditorSnapshot(data: Data(testConfig.utf8))
    }

    @Test(arguments: ["Middle Click", "Volume Strip", "Close Tab", "Back", "Zoom", "Hold"])
    func eachRuleFiresInSimulation(_ name: String) async throws {
        let rule = try #require(snapshot.rule(named: name))
        let outcome = await RuleTester.test(ruleID: rule.id, in: snapshot)
        #expect(outcome.succeeded, "\(name): \(outcome.message)")
        if name == "Volume Strip", case .fired(let steps) = outcome { #expect(steps > 0) }
    }

    @Test func aDisabledRuleIsTestedAsIfItWereOnAndLosesToTheRuleBeforeIt() async throws {
        let rule = try #require(snapshot.rule(named: "Shadow"))
        let outcome = await RuleTester.test(ruleID: rule.id, in: snapshot)
        #expect(outcome == .otherRuleFired("Middle Click"))
        #expect(outcome.message == "\"Middle Click\" would fire instead")
    }

    @Test func theTestedFileIsNotTheUsersFile() async throws {
        let file = try TemporaryConfig(testConfig)
        defer { file.cleanUp() }
        let rule = try #require(snapshot.rule(named: "Shadow"))
        _ = await RuleTester.test(ruleID: rule.id, in: try EditorSnapshot(data: Data(contentsOf: file.url)))
        #expect(try file.read() == testConfig)
    }

    @Test func phrasesFollowTheTrigger() throws {
        let strip = try #require(snapshot.rule(named: "Volume Strip"))
        let start = RuleTester.startPoint(for: strip, zones: snapshot.config.zones)
        #expect(abs(start.0 - 0.9) < 1e-9)
        let phrase = try #require(RuleTester.phrase(for: strip, thresholds: Thresholds(), start: start))
        #expect(phrase.fingers == 2)
        let safari = snapshot.config.profiles.first { $0.name == "Safari" }
        #expect(RuleTester.frontmost(for: safari) == "com.apple.Safari")
    }
}
