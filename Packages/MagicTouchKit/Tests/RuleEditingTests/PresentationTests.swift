import ConfigModel
import ConfigStore
import Foundation
import Testing

@testable import RuleEditing

private let right = Zone.preset(.rightEdge, id: StableID.zone("Right Edge"))

private func rule(_ fingers: Int, _ gesture: Gesture, zone: Zone? = nil, action: Action = .none) -> Rule {
    Rule(
        name: "R", profileID: StableID.profile("Default"),
        trigger: Trigger(fingers: fingers, zoneID: zone?.id, gesture: gesture), action: action)
}

@Test func triggerChipsAreCompact() {
    let zones = [right]
    #expect(
        RulePresentation.triggerChip(rule(2, .slide(axis: .vertical, invert: false), zone: right).trigger, zones: zones)
            == "2·↕ Right Edge")
    #expect(RulePresentation.triggerChip(rule(3, .tap).trigger, zones: zones) == "3·tap")
    #expect(RulePresentation.triggerChip(rule(4, .swipe(direction: .upLeft)).trigger, zones: zones) == "4·↖")
    #expect(
        RulePresentation.triggerChip(rule(2, .edgeSwipe(edge: .right, direction: .left)).trigger, zones: zones)
            == "2·⇥←")
    #expect(RulePresentation.triggerChip(rule(2, .doubleTap).trigger, zones: zones) == "2·double-tap")
}

@Test func generatedNamesDescribeTheRule() {
    let zones = [right]
    #expect(
        RulePresentation.autoName(
            for: rule(
                2, .slide(axis: .vertical, invert: false), zone: right,
                action: .adjust(target: .volume, fine: false, invert: false)), zones: zones)
            == "2-finger slide on Right Edge → Volume")
    #expect(
        RulePresentation.autoName(
            for: rule(3, .tap, action: .mouseClick(button: .middle, count: 1, modifiers: [])), zones: zones)
            == "3-finger tap → Middle Click")
    #expect(
        RulePresentation.autoName(
            for: rule(4, .swipe(direction: .downRight), action: .system(command: .appExpose)), zones: zones)
            == "4-finger swipe down-right → App Exposé")
    #expect(RuleEditorModel.hasGeneratedName(rule(3, .tap), zones: zones) == false)
    var generated = rule(3, .tap)
    generated.name = RulePresentation.autoName(for: generated, zones: zones) + " 2"
    #expect(RuleEditorModel.hasGeneratedName(generated, zones: zones))
}

@Test func actionLabelsAndSymbols() {
    #expect(RulePresentation.actionLabel(.keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W")) == "⌘W")
    #expect(RulePresentation.actionLabel(.openApp(bundleID: "com.apple.Terminal", toggle: false)) == "Terminal")
    #expect(RulePresentation.actionLabel(.system(command: .switchToSpace(2))) == "Switch to Space 2")
    #expect(RulePresentation.actionLabel(.mouseClick(button: .left, count: 2, modifiers: [])) == "Double Left Click")
    #expect(RulePresentation.actionLabel(.window(command: .leftHalf)) == "Left Half")
    #expect(RulePresentation.title("keyboardBacklightUp") == "Keyboard Backlight Up")
    for kind in ActionKind.allCases {
        #expect(!RulePresentation.symbol(kind.defaultAction).isEmpty)
        #expect(ActionKind(kind.defaultAction) == kind)
    }
    for kind in GestureKind.allCases {
        #expect(GestureKind(kind.gesture(from: .tap)) == kind)
    }
    #expect(GestureKind.edgeSwipe.gesture(from: .swipe(direction: .left)) == .edgeSwipe(edge: .right, direction: .left))
}

@Test func keysStringsRoundTrip() throws {
    for text in ["cmd+w", "cmd+shift+t", "ctrl+left", "cmd+opt+escape", "f5", "cmd+=", "space", "fn+f"] {
        let shortcut = try KeyShortcutParser.parse(text)
        let keys = try #require(KeyShortcutParser.keysString(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers))
        let again = try KeyShortcutParser.parse(keys)
        #expect(again == shortcut)
    }
    #expect(KeyShortcutParser.keysString(keyCode: 17, modifiers: [.shift, .cmd]) == "cmd+shift+t")
    #expect(KeyShortcutParser.keysString(keyCode: 999, modifiers: []) == nil)
}

@Test func theRecorderReadsModifierFlags() {
    let flags = ShortcutRecording.Flag.self
    #expect(ShortcutRecording.shortcut(keyCode: 17, flags: flags.command | flags.shift)?.display == "⇧⌘T")
    // Arrow keys set the function flag by themselves; it is not a modifier then.
    let arrow = ShortcutRecording.shortcut(keyCode: 123, flags: flags.control | flags.function)
    #expect(arrow?.modifiers == [.ctrl])
    #expect(ShortcutRecording.modifiers(keyCode: 3, flags: flags.function) == [.fn])
    #expect(ShortcutRecording.shortcut(keyCode: 500, flags: 0) == nil)
}

@Test func conflictsAreShownFromBothSides() {
    let first = rule(4, .swipe(direction: .up))
    var second = rule(4, .swipe(direction: .up))
    second.id = UUID()
    second.name = "Other"
    let config = MagicTouchConfig(
        profiles: [Profile(id: StableID.profile("Default"), name: "Default")], rules: [first, second])
    let system = SystemGesture(
        id: "x", title: "Mission Control", enabled: true, fingers: 4, kind: .swipeVertical, suppressible: false,
        settingsPath: "Trackpad")
    let conflicts = ConflictAnalyzer.analyze(config, systemGestures: [system])
    let items = ConflictItem.items(for: first.id, conflicts: conflicts, rules: config.rules)
    #expect(items.contains { $0.fixes.contains(.disableRule(id: second.id, name: "Other")) })
    #expect(items.contains { $0.fixes.contains(.openTrackpadSettings) })
    #expect(ConflictItem.flaggedRules(conflicts).isSuperset(of: [first.id, second.id]))
}
