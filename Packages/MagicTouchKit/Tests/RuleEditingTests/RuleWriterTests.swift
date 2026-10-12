import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

@Test func aPresetTheFileDoesNotMentionIsWrittenByName() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Middle Click"))
    rule.trigger.zoneID = ZoneLookup.presetID(.bottomEdge)
    let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
    #expect(after.document.rules[0].object?["trigger"]?.object?["zone"] == .string("Bottom Edge"))
    let zone = try #require(after.config.zones.first { $0.builtInPreset == .bottomEdge })
    #expect(after.rule(named: "Middle Click")?.trigger.zoneID == zone.id)

    rule = try #require(after.rule(named: "Middle Click"))
    rule.trigger.zoneID = nil
    let whole = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: after))
    #expect(whole.document.rules[0].object?["trigger"]?.object?["zone"] == nil)
}

@Test func thresholdsFeedbackAndClaimEarlyAreWrittenSparsely() throws {
    let before = try snapshot()
    var rule = try #require(before.rule(named: "Volume Strip"))
    var overrides = ThresholdOverrides()
    overrides.slideStep = 0.06
    rule.trigger.thresholds = overrides
    rule.trigger.claimEarly = true
    rule.feedback = FeedbackOverride(hud: false)
    rule.priority = 3
    let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
    let object = try #require(after.document.rules[2].object)
    #expect(object["trigger"]?.object?["thresholds"] == .object(["slideStep": .number(0.06)]))
    #expect(object["trigger"]?.object?["claimEarly"] == .bool(true))
    #expect(object["feedback"] == .object(["hud": .bool(false)]))
    #expect(object["priority"] == .number(3))
    #expect(
        after.rule(named: "Volume Strip")
            == {
                var expected = rule
                expected.id = StableID.rule("Volume Strip")
                return expected
            }())

    var cleared = try #require(after.rule(named: "Volume Strip"))
    cleared.trigger.thresholds = nil
    cleared.trigger.claimEarly = nil
    cleared.feedback = nil
    cleared.priority = 0
    let reset = try EditorSnapshot(data: RuleEdits.update(cleared, replacing: cleared.id, in: after))
    let resetObject = try #require(reset.document.rules[2].object)
    #expect(resetObject["trigger"]?.object?["thresholds"] == nil)
    #expect(resetObject["feedback"] == nil)
    #expect(resetObject["priority"] == .number(0))  // it was written, so it stays (as the user would expect)
}

@Test func everyActionTypeRoundTripsThroughTheReadableForm() throws {
    let actions: [Action] =
        ActionKind.allCases.map(\.defaultAction) + [
            .mouseClick(button: .right, count: 2, modifiers: [.cmd]),
            .systemKey(key: .volumeUp, fine: true),
            .system(command: .switchToSpace(3)),
            .system(command: .screenshot(.selection)),
            .openFile(path: "~/Desktop", withAppBundleID: "com.apple.Preview"),
            .shell(command: "echo hi", shell: "/bin/bash", timeoutSec: 30),
            .keyShortcut(keyCode: 102, modifiers: [.cmd], display: "⌘?"),
        ]
    for action in actions {
        let before = try snapshot()
        var rule = try #require(before.rule(named: "Middle Click"))
        rule.action = action
        let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
        #expect(after.rule(named: "Middle Click")?.action == action, "\(action)")
    }
}

@Test func everyGestureRoundTrips() throws {
    let gestures: [Gesture] =
        GestureKind.allCases.map { $0.gesture(from: .tap) } + [
            .longPress(repeatIntervalMs: 250), .slide(axis: .horizontal, invert: true),
            .pinch(direction: .outward, continuous: true), .rotate(direction: .counterClockwise, continuous: true),
            .edgeSwipe(edge: .left, direction: .right), .swipe(direction: .downLeft),
        ]
    for gesture in gestures {
        let before = try snapshot()
        var rule = try #require(before.rule(named: "Volume Strip"))
        rule.trigger.gesture = gesture
        let after = try EditorSnapshot(data: RuleEdits.update(rule, replacing: rule.id, in: before))
        #expect(after.rule(named: "Volume Strip")?.trigger.gesture == gesture, "\(gesture)")
    }
}
