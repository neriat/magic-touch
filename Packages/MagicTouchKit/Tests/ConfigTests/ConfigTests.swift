import Foundation
import Testing

@testable import ConfigModel
@testable import ConfigStore

/// Encodes `value`, decodes it back and checks it is unchanged.
private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(value)
    return try JSONDecoder().decode(T.self, from: data)
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

private func encodeObject(_ value: some Encodable) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

// MARK: - Gesture

private let allGestures: [Gesture] =
    [
        .tap, .doubleTap, .longPress(repeatIntervalMs: nil), .longPress(repeatIntervalMs: 150),
        .edgeSwipe(edge: .left, direction: .right), .edgeSwipe(edge: .bottom, direction: .up),
        .slide(axis: .vertical, invert: false), .slide(axis: .horizontal, invert: true),
        .pinch(direction: .inward, continuous: false), .pinch(direction: .outward, continuous: true),
        .rotate(direction: .clockwise, continuous: false), .rotate(direction: .counterClockwise, continuous: true),
        .tipTap(side: .left), .tipTap(side: .right),
        .click, .doubleClick, .longClick(repeatIntervalMs: nil), .longClick(repeatIntervalMs: 200),
    ] + Direction.allCases.map { Gesture.swipe(direction: $0) }

@Test(arguments: allGestures)
func gestureRoundTrips(_ gesture: Gesture) throws {
    #expect(try roundTrip(gesture) == gesture)
    #expect(try encodeObject(gesture)["type"] as? String == gesture.typeName)
}

@Test func gestureJSONMatchesTheSpec() throws {
    #expect(try decode(Gesture.self, #"{"type":"swipe","direction":"up"}"#) == .swipe(direction: .up))
    #expect(
        try decode(Gesture.self, #"{"type":"slide","axis":"vertical","invert":false}"#)
            == .slide(axis: .vertical, invert: false))
    #expect(try decode(Gesture.self, #"{"type":"longPress"}"#) == .longPress(repeatIntervalMs: nil))
    #expect(
        try decode(Gesture.self, #"{"type":"pinch","direction":"in"}"#) == .pinch(direction: .inward, continuous: false)
    )
    #expect(
        try decode(Gesture.self, #"{"type":"rotate","direction":"ccw"}"#)
            == .rotate(direction: .counterClockwise, continuous: false))
}

@Test func unknownGesturesArePreserved() throws {
    let json = #"{"type":"forceTouch","pressure":0.8,"nested":{"a":[1,true,null,"x"]}}"#
    let gesture = try decode(Gesture.self, json)
    guard case .unsupported(let raw) = gesture else {
        Issue.record("expected .unsupported, got \(gesture)")
        return
    }
    #expect(raw.typeName == "forceTouch")
    #expect(gesture.typeName == "forceTouch")
    #expect(try roundTrip(gesture) == gesture)
    let reencoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(gesture)) as? NSDictionary
    let original = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary
    #expect(reencoded == original)
    // An object without a type is kept too.
    #expect(try decode(Gesture.self, #"{"x":1}"#) == .unsupported(raw: .object(["x": .number(1)])))
}

@Test func directionHelpers() {
    #expect(Direction.nearest(toDegrees: 0) == .right)
    #expect(Direction.nearest(toDegrees: 44) == .upRight)
    #expect(Direction.nearest(toDegrees: 91) == .up)
    #expect(Direction.nearest(toDegrees: -90) == .down)
    #expect(Direction.nearest(toDegrees: 350) == .right)
    #expect(Direction.nearest(toDegrees: 200) == .left)
    for direction in Direction.allCases {
        #expect(Direction.nearest(toDegrees: direction.angleDegrees) == direction)
        #expect(!direction.symbol.isEmpty)
    }
    #expect(Direction.upLeft.isDiagonal)
    #expect(!Direction.up.isDiagonal)
}

// MARK: - Action

private let allActions: [Action] =
    [
        .none,
        .mouseClick(button: .middle, count: 1, modifiers: []),
        .mouseClick(button: .back, count: 2, modifiers: [.cmd, .shift]),
        .keyShortcut(keyCode: 17, modifiers: [.cmd, .shift], display: "⌘⇧T"),
        .systemKey(key: .volumeUp, fine: true),
        .adjust(target: .volume, fine: false, invert: false),
        .stepped(
            increase: .systemKey(key: .brightnessUp, fine: false),
            decrease: .systemKey(key: .brightnessDown, fine: false)),
        .system(command: .missionControl),
        .system(command: .switchToSpace(3)),
        .system(command: .screenshot(.selection)),
        .openApp(bundleID: "com.apple.Terminal", toggle: true),
        .openURL(url: URL(string: "https://example.com/a?b=c")!),
        .openFile(path: "/tmp/x.txt", withAppBundleID: nil),
        .openFile(path: "/tmp/x.txt", withAppBundleID: "com.apple.TextEdit"),
        .shortcut(name: "Make GIF"),
        .appleScript(source: "beep"),
        .shell(command: "echo hi", shell: "/bin/zsh", timeoutSec: 10),
        .window(command: .leftHalf),
        .sequence(steps: [.none, .window(command: .maximize)], delayMs: 50),
    ]
    + MouseButton.allCases.map { Action.mouseClick(button: $0, count: 1, modifiers: Modifier.allCases) }
    + SystemKey.allCases.map { Action.systemKey(key: $0, fine: false) }
    + AdjustTarget.allCases.map { Action.adjust(target: $0, fine: true, invert: true) }
    + WindowCommand.allCases.map { Action.window(command: $0) }

@Test(arguments: allActions)
func actionRoundTrips(_ action: Action) throws {
    #expect(try roundTrip(action) == action)
    #expect(try encodeObject(action)["type"] as? String == action.typeName)
}

private let allSystemCommands: [SystemCommand] =
    [
        .missionControl, .appExpose, .showDesktop, .launchpad, .notificationCenter, .spotlight, .nextSpace,
        .previousSpace, .switchToSpace(1), .lockScreen, .sleepDisplay, .dictation, .siri, .forceQuitDialog,
    ] + SystemCommand.ScreenshotKind.allCases.map { SystemCommand.screenshot($0) }

@Test(arguments: allSystemCommands)
func systemCommandRoundTrips(_ command: SystemCommand) throws {
    let action = Action.system(command: command)
    #expect(try roundTrip(action) == action)
    #expect(!command.name.isEmpty)
}

@Test func systemCommandJSON() throws {
    #expect(
        try decode(Action.self, #"{"type":"system","command":"missionControl"}"#) == .system(command: .missionControl))
    #expect(
        try decode(Action.self, #"{"type":"system","command":{"type":"switchToSpace","space":2}}"#)
            == .system(command: .switchToSpace(2)))
    #expect(
        try decode(Action.self, #"{"type":"system","command":{"type":"lockScreen"}}"#) == .system(command: .lockScreen))
    let unknownString = try decode(SystemCommand.self, #""teleport""#)
    #expect(unknownString == .unsupported(raw: .string("teleport")))
    #expect(unknownString.name == "teleport")
    #expect(try roundTrip(unknownString) == unknownString)
    let unknownObject = try decode(SystemCommand.self, #"{"type":"warp","speed":9}"#)
    #expect(unknownObject.name == "warp")
    #expect(try roundTrip(unknownObject) == unknownObject)
}

@Test func actionDefaultsForMissingFields() throws {
    #expect(
        try decode(Action.self, #"{"type":"mouseClick","button":"middle"}"#)
            == .mouseClick(button: .middle, count: 1, modifiers: []))
    #expect(
        try decode(Action.self, #"{"type":"shell","command":"ls"}"#)
            == .shell(command: "ls", shell: "/bin/zsh", timeoutSec: 10))
}

@Test func unknownActionsArePreserved() throws {
    let action = try decode(Action.self, #"{"type":"teleport","to":"Mars","fast":true}"#)
    guard case .unsupported = action else {
        Issue.record("expected .unsupported, got \(action)")
        return
    }
    #expect(action.typeName == "teleport")
    #expect(try roundTrip(action) == action)
    // Nested inside a known action.
    let sequence = try decode(Action.self, #"{"type":"sequence","steps":[{"type":"teleport"}],"delayMs":5}"#)
    #expect(try roundTrip(sequence) == sequence)
}

// MARK: - Zones, profiles, rules, settings

@Test func zonePresets() throws {
    for preset in ZonePreset.allCases {
        let zone = Zone.preset(preset)
        #expect(zone.builtInPreset == preset)
        #expect(zone.rect.area > 0)
        #expect(zone.color.components != nil)
        #expect(try roundTrip(zone) == zone)
    }
    #expect(ZonePreset.rightEdge.rect == NormRect(x: 0.8, y: 0, width: 0.2, height: 1))
    #expect(ZonePreset.topLeft.rect == NormRect(x: 0, y: 0.75, width: 0.25, height: 0.25))
    #expect(HexColor("nope").components == nil)
    #expect(HexColor("#FF0000").components?.red == 1)
}

@Test func normRectBoundaries() {
    let rect = NormRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3)
    #expect(rect.contains(x: 0.2, y: 0.2))  // inclusive at the start
    #expect(!rect.contains(x: 0.5, y: 0.3))  // exclusive at the end
    #expect(!rect.contains(x: 0.3, y: 0.5))
    #expect(!rect.contains(x: 0.19, y: 0.3))
    // Edges on the pad border are open-ended.
    let right = ZonePreset.rightEdge.rect
    #expect(right.contains(x: 1.0, y: 1.0))
    #expect(right.contains(x: 1.03, y: -0.01))
    #expect(!right.contains(x: 0.79, y: 0.5))
    #expect(NormRect.unit.contains(x: -0.02, y: 1.02))
}

@Test func profileScopesRoundTrip() throws {
    for scope: Profile.Scope in [.global(exclude: ["com.a"]), .apps(include: ["com.b"]), .disableIn(apps: ["com.c"])] {
        let profile = Profile(name: "P", scope: scope)
        #expect(try roundTrip(profile) == profile)
    }
    #expect(Profile.Scope.apps(include: []).isAppSpecific)
    #expect(!Profile.Scope.global(exclude: []).isAppSpecific)
    #expect(try decode(Profile.Scope.self, #"{"type":"global"}"#) == .global(exclude: []))
    #expect(throws: DecodingError.self) { try decode(Profile.Scope.self, #"{"type":"moon"}"#) }
}

@Test func ruleRoundTrips() throws {
    var overrides = ThresholdOverrides()
    overrides.slideStep = 0.05
    overrides.swipeFireMode = .onLift
    let rule = Rule(
        name: "Volume", dryRun: true, profileID: UUID(), priority: 3,
        trigger: Trigger(
            fingers: 2, zoneID: UUID(), zoneMode: .stay, gesture: .slide(axis: .vertical, invert: false),
            thresholds: overrides, claimEarly: true),
        action: .adjust(target: .volume, fine: false, invert: false),
        feedback: FeedbackOverride(hud: false, haptic: true, sound: nil), cooldownMs: 100, icon: "speaker",
        notes: "n")
    #expect(try roundTrip(rule) == rule)
    for mode in ZoneMode.allCases {
        let trigger = Trigger(fingers: 1, zoneMode: mode, gesture: .tap)
        #expect(try roundTrip(trigger) == trigger)
    }
    #expect(try decode(Trigger.self, #"{"fingers":3,"gesture":{"type":"tap"}}"#).zoneMode == .start)
}

@Test func thresholdDefaultsMatchTheSpec() throws {
    let defaults = Thresholds.defaults
    #expect(defaults.settleTime == 0.060)
    #expect(defaults.tapMaxDuration == 0.200)
    #expect(defaults.tapMaxMovement == 0.030)
    #expect(defaults.doubleTapInterval == 0.300)
    #expect(defaults.longPressDuration == 0.500)
    #expect(defaults.swipeMinDistance == 0.120)
    #expect(defaults.swipeMaxDuration == 0.800)
    #expect(defaults.swipeDirectionRatio == 2.0)
    #expect(defaults.swipeFireMode == .onThreshold)
    #expect(defaults.slideActivation == 0.020)
    #expect(defaults.slideStep == 0.040)
    #expect(!defaults.slideAcceleration)
    #expect(defaults.pinchMinScale == 0.25)
    #expect(defaults.rotateMinAngleDeg == 20)
    #expect(defaults.edgeWidth == 0.050)
    #expect(defaults.palmSizeThreshold == 1.6)
    #expect(try decode(Thresholds.self, "{}") == defaults)
    #expect(try roundTrip(defaults) == defaults)
}

@Test func thresholdOverridesApply() throws {
    var all = ThresholdOverrides()
    all.settleTime = 1
    all.tapMaxDuration = 2
    all.tapMaxMovement = 3
    all.doubleTapInterval = 4
    all.longPressDuration = 5
    all.swipeMinDistance = 6
    all.swipeMaxDuration = 7
    all.swipeDirectionRatio = 8
    all.swipeFireMode = .onLift
    all.slideActivation = 9
    all.slideStep = 10
    all.slideAcceleration = true
    all.pinchMinScale = 11
    all.rotateMinAngleDeg = 12
    all.edgeWidth = 13
    let applied = all.applied(to: .defaults)
    #expect(applied.settleTime == 1 && applied.tapMaxDuration == 2 && applied.tapMaxMovement == 3)
    #expect(applied.doubleTapInterval == 4 && applied.longPressDuration == 5 && applied.swipeMinDistance == 6)
    #expect(applied.swipeMaxDuration == 7 && applied.swipeDirectionRatio == 8 && applied.swipeFireMode == .onLift)
    #expect(applied.slideActivation == 9 && applied.slideStep == 10 && applied.slideAcceleration)
    #expect(applied.pinchMinScale == 11 && applied.rotateMinAngleDeg == 12 && applied.edgeWidth == 13)
    #expect(ThresholdOverrides().applied(to: .defaults) == .defaults)
    #expect(try roundTrip(all) == all)
}

@Test func settingsRoundTripAndDefaults() throws {
    var settings = Settings()
    settings.pauseShortcutName = "pause"
    settings.disabledDeviceIDs = [42]
    settings.logLevel = .debug
    settings.hud.position = .nearCursor
    settings.hud.size = .large
    #expect(try roundTrip(settings) == settings)
    #expect(try decode(Settings.self, "{}") == Settings())
    #expect(try decode(HUDSettings.self, "{}") == HUDSettings())
    for level in LogLevel.allCases {
        settings.logLevel = level
        #expect(try roundTrip(settings) == settings)
    }
}

// MARK: - Example config (docs/06 §6)

private let exampleConfig = """
    {
      "schemaVersion": 1,
      "settings": {
        "thresholds": {
          "settleTime": 0.06, "tapMaxDuration": 0.2, "tapMaxMovement": 0.03,
          "doubleTapInterval": 0.3, "longPressDuration": 0.5,
          "swipeMinDistance": 0.12, "swipeMaxDuration": 0.8, "swipeDirectionRatio": 2.0,
          "swipeFireMode": "onThreshold", "slideActivation": 0.02, "slideStep": 0.04,
          "slideAcceleration": false, "pinchMinScale": 0.25, "rotateMinAngleDeg": 20,
          "edgeWidth": 0.05, "palmSizeThreshold": 1.6
        },
        "launchAtLogin": true, "showMenuBarIcon": true, "showDockIcon": false,
        "hud": { "enabled": true, "position": "bottom", "showDryRun": true, "showErrors": false },
        "haptics": true, "sound": false, "palmRejection": true, "ignoreAfterTypingMs": 0,
        "disabledDeviceIDs": [], "globalDryRun": false, "logLevel": "info"
      },
      "zones": [
        { "id": "6F1C0000-0000-0000-0000-000000000001", "name": "Right Edge",
          "rect": { "x": 0.8, "y": 0.0, "width": 0.2, "height": 1.0 }, "color": "#FF9F0A",
          "builtInPreset": "rightEdge" }
      ],
      "profiles": [
        { "id": "A0000000-0000-0000-0000-000000000001", "name": "Default", "enabled": true,
          "scope": { "type": "global", "exclude": [] } }
      ],
      "rules": [
        {
          "id": "B0000000-0000-0000-0000-000000000001", "name": "Middle Click", "enabled": true, "dryRun": false,
          "profileID": "A0000000-0000-0000-0000-000000000001", "priority": 0, "cooldownMs": 0,
          "trigger": { "fingers": 3, "zoneID": null, "zoneMode": "start", "gesture": { "type": "tap" } },
          "action": { "type": "mouseClick", "button": "middle", "count": 1, "modifiers": [] }
        },
        {
          "id": "B0000000-0000-0000-0000-000000000002", "name": "Volume Strip", "enabled": true, "dryRun": false,
          "profileID": "A0000000-0000-0000-0000-000000000001", "priority": 0, "cooldownMs": 0,
          "trigger": { "fingers": 2, "zoneID": "6F1C0000-0000-0000-0000-000000000001", "zoneMode": "start",
                       "gesture": { "type": "slide", "axis": "vertical", "invert": false },
                       "thresholds": { "slideStep": 0.04 } },
          "action": { "type": "adjust", "target": "volume", "fine": false, "invert": false }
        }
      ]
    }
    """

@Test func exampleConfigDecodes() throws {
    let config = try decode(MagicTouchConfig.self, exampleConfig)
    #expect(config.schemaVersion == MagicTouchConfig.currentSchemaVersion)
    #expect(config.settings.thresholds == .defaults)
    #expect(config.settings.launchAtLogin)
    #expect(config.zones.first?.builtInPreset == .rightEdge)
    #expect(config.rules.count == 2)
    #expect(config.rules[0].trigger.gesture == .tap)
    #expect(config.rules[0].action == .mouseClick(button: .middle, count: 1, modifiers: []))
    #expect(config.rules[1].trigger.thresholds?.slideStep == 0.04)
    #expect(try roundTrip(config) == config)
    #expect(try roundTrip(MagicTouchConfig()) == MagicTouchConfig())
}

@Test func jsonValueRoundTrips() throws {
    let value = JSONValue.object([
        "a": .array([.null, .bool(false), .number(1.5), .string("s")]), "b": .object([:]),
    ])
    #expect(try roundTrip(value) == value)
    #expect(value.typeName == nil)
    #expect(JSONValue.object(["type": .string("t")]).typeName == "t")
}

// MARK: - Click gestures (docs/06 §9)

@Test func clickGesturesDecodeFromTheDocumentedJSON() throws {
    let decoder = JSONDecoder()
    #expect(try decoder.decode(Gesture.self, from: Data(#"{"type":"click"}"#.utf8)) == .click)
    #expect(try decoder.decode(Gesture.self, from: Data(#"{"type":"doubleClick"}"#.utf8)) == .doubleClick)
    #expect(
        try decoder.decode(Gesture.self, from: Data(#"{"type":"longClick","repeatIntervalMs":150}"#.utf8))
            == .longClick(repeatIntervalMs: 150))
    let plain = try decoder.decode(Gesture.self, from: Data(#"{"type":"longClick"}"#.utf8))
    #expect(plain == .longClick(repeatIntervalMs: nil))
}

@Test func clickThresholdsDefaultAndOverride() throws {
    let defaults = Thresholds()
    #expect(defaults.clickMaxDuration == 0.5 && defaults.clickMaxMovement == 0.03)
    #expect(defaults.doubleClickInterval == 0.35 && defaults.longClickDuration == 0.5)
    let decoded = try JSONDecoder().decode(Thresholds.self, from: Data(#"{"doubleClickInterval":0.4}"#.utf8))
    #expect(decoded.doubleClickInterval == 0.4 && decoded.longClickDuration == 0.5)
    var overrides = ThresholdOverrides()
    overrides.longClickDuration = 0.8
    overrides.clickMaxMovement = 0.05
    let applied = overrides.applied(to: defaults)
    #expect(applied.longClickDuration == 0.8 && applied.clickMaxMovement == 0.05 && applied.clickMaxDuration == 0.5)
}
