import ConfigModel
import Foundation
import Testing

@testable import ConfigStore

private func load(_ json: String) throws -> LoadedConfig {
    try ConfigLoader.load(data: Data(json.utf8))
}

// MARK: - Key shortcuts

@Test func keyShortcutsParse() throws {
    let shortcut = try KeyShortcutParser.parse("cmd+shift+t")
    #expect(shortcut.keyCode == 17)
    #expect(shortcut.modifiers == [.shift, .cmd])
    #expect(shortcut.display == "⇧⌘T")
    #expect(try KeyShortcutParser.parse("ctrl+left").keyCode == 123)
    #expect(try KeyShortcutParser.parse("Ctrl + Left").display == "⌃←")
    #expect(try KeyShortcutParser.parse("opt+cmd+escape").display == "⌥⌘⎋")
    #expect(try KeyShortcutParser.parse("alt+f5").keyCode == 96)
    #expect(try KeyShortcutParser.parse("f20").keyCode == 90)
    #expect(try KeyShortcutParser.parse("cmd+plus").keyCode == 24)
    #expect(try KeyShortcutParser.parse("cmd++").keyCode == 24)
    #expect(try KeyShortcutParser.parse("cmd+/").keyCode == 44)
    #expect(try KeyShortcutParser.parse("space").display == "Space")
}

@Test(arguments: ["", "cmd+", "hyper+w", "cmd+cmd+w", "cmd+w+q", "cmd+banana"])
func badKeyShortcutsFail(_ text: String) {
    #expect(throws: KeyShortcutParser.ParseError.self) { try KeyShortcutParser.parse(text) }
}

// MARK: - Hand-written configs

@Test func minimalConfigLoads() throws {
    let loaded = try load(#"{"schemaVersion": 1, "rules": []}"#)
    #expect(loaded.config.rules.isEmpty)
    #expect(loaded.issues.isEmpty)
    #expect(loaded.config.profiles.map(\.name) == ["Default"])
    #expect(loaded.config.settings == Settings())
}

@Test func shortFormsGetDefaultsAndStableIDs() throws {
    let json = """
        {"schemaVersion": 1, "rules": [
          {"name": "Middle Click", "trigger": {"fingers": 3, "gesture": {"type": "tap"}},
           "action": {"type": "mouseClick", "button": "middle"}},
          {"name": "Launch Terminal", "trigger": {"fingers": 2, "zone": "Left Edge", "gesture": "swipe up"},
           "action": {"type": "openApp", "bundleID": "com.apple.Terminal"}}
        ]}
        """
    let loaded = try load(
        json.replacingOccurrences(
            of: #""gesture": "swipe up""#, with: #""gesture": {"type": "swipe", "direction": "up"}"#))
    #expect(loaded.errors.isEmpty)
    let rules = loaded.config.rules
    #expect(rules.count == 2)
    let middle = rules[0]
    #expect(middle.id == StableID.rule("Middle Click"))
    #expect(middle.enabled && !middle.dryRun && middle.priority == 0 && middle.cooldownMs == 0)
    #expect(middle.trigger.zoneMode == .start && middle.trigger.zoneID == nil)
    #expect(middle.action == .mouseClick(button: .middle, count: 1, modifiers: []))
    #expect(middle.profileID == StableID.profile("Default"))
    // "Left Edge" is a preset; it is added implicitly.
    let zone = try #require(loaded.config.zones.first)
    #expect(zone.name == "Left Edge" && zone.builtInPreset == .leftEdge && zone.rect == ZonePreset.leftEdge.rect)
    #expect(rules[1].trigger.zoneID == zone.id)
    #expect(rules[1].action == .openApp(bundleID: "com.apple.Terminal", toggle: false))
    // IDs are stable across loads.
    #expect(try load(json).config.rules.first?.id == middle.id)
}

@Test func zonesAndProfilesResolveByName() throws {
    let json = """
        {"schemaVersion": 1,
         "zones": [{"name": "Strip", "rect": {"x": 0.9, "y": 0, "width": 0.1, "height": 1}}, "topEdge"],
         "profiles": [{"name": "Safari", "scope": {"type": "apps", "include": ["com.apple.Safari"]}}],
         "rules": [
           {"name": "A", "profile": "Safari", "trigger": {"fingers": 2, "zone": "strip", "gesture": {"type": "tap"}},
            "action": {"type": "keyShortcut", "keys": "cmd+w"}},
           {"name": "B", "trigger": {"fingers": 3, "zone": "rightEdge", "gesture": {"type": "tap"}},
            "action": {"type": "none"}},
           {"name": "C", "trigger": {"fingers": 3, "zone": "Top Edge", "gesture": {"type": "doubleTap"}},
            "action": "none"}
         ]}
        """
    let loaded = try load(json)
    #expect(loaded.errors.isEmpty)
    let zones = Dictionary(uniqueKeysWithValues: loaded.config.zones.map { ($0.name, $0.id) })
    #expect(Set(zones.keys) == ["Strip", "Top Edge", "Right Edge"])
    let rules = loaded.config.rules
    #expect(rules[0].trigger.zoneID == zones["Strip"])
    #expect(rules[0].profileID == StableID.profile("Safari"))
    #expect(rules[0].action == .keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W"))
    #expect(rules[1].trigger.zoneID == zones["Right Edge"])
    #expect(rules[2].trigger.zoneID == zones["Top Edge"])
    #expect(rules[2].action == Action.none)
}

@Test func systemCommandsAcceptStringsAndObjects() throws {
    let json = """
        {"schemaVersion": 1, "rules": [
          {"name": "A", "trigger": {"fingers": 4, "gesture": {"type": "swipe", "direction": "up"}},
           "action": {"type": "system", "command": "missionControl"}},
          {"name": "B", "trigger": {"fingers": 4, "gesture": {"type": "swipe", "direction": "left"}},
           "action": {"type": "system", "command": {"type": "switchToSpace", "space": 2}}},
          {"name": "C", "trigger": {"fingers": 2, "gesture": {"type": "pinch", "direction": "in"}},
           "action": {"type": "system", "command": {"type": "screenshot", "kind": "selection"}}}
        ]}
        """
    let rules = try load(json).config.rules
    #expect(
        rules.map(\.action) == [
            .system(command: .missionControl), .system(command: .switchToSpace(2)),
            .system(command: .screenshot(.selection)),
        ])
    #expect(rules[2].trigger.gesture == .pinch(direction: .inward, continuous: false))
}

@Test func brokenRulesAreSkippedAndReportedWithPaths() throws {
    let json = """
        {"schemaVersion": 1, "rules": [
          {"name": "Good", "trigger": {"fingers": 3, "gesture": {"type": "tap"}}, "action": {"type": "none"}},
          {"name": "Bad Zone", "trigger": {"fingers": 2, "zone": "Nowhere", "gesture": {"type": "tap"}},
           "action": {"type": "none"}},
          {"name": "Bad Keys", "trigger": {"fingers": 2, "gesture": {"type": "tap"}},
           "action": {"type": "keyShortcut", "keys": "cmd+banana"}},
          {"name": "Bad Direction", "trigger": {"fingers": 2, "gesture": {"type": "swipe", "direction": "sideways"}},
           "action": {"type": "none"}},
          {"name": "Too Many", "trigger": {"fingers": 7, "gesture": {"type": "tap"}}, "action": {"type": "none"}},
          {"name": "Good", "trigger": {"fingers": 1, "gesture": {"type": "tap"}}, "action": {"type": "none"}},
          {"trigger": {"fingers": 1, "gesture": {"type": "tap"}}, "action": {"type": "none"}}
        ]}
        """
    let loaded = try load(json)
    #expect(loaded.config.rules.map(\.name) == ["Good"])
    #expect(loaded.totalRules == 7)
    #expect(loaded.skippedRules.map(\.path) == (1...6).map { "rules[\($0)]" })
    let byPath = Dictionary(grouping: loaded.errors, by: \.path)
    #expect(byPath["rules[1]"]?.first?.field == "trigger.zone")
    #expect(byPath["rules[2]"]?.first?.message.contains("banana") == true)
    #expect(byPath["rules[3]"]?.first?.message.contains("sideways") == true)
    #expect(byPath["rules[4]"]?.first?.field == "trigger.fingers")
    #expect(byPath["rules[5]"]?.first?.message == "duplicate rule name")
    #expect(byPath["rules[6]"]?.first?.field == "name")
    let line = try #require(byPath["rules[1]"]?.first).description
    #expect(line.hasPrefix("✘ rules[1] \"Bad Zone\": trigger.zone — no zone named \"Nowhere\""))
}

@Test func unknownKeysWarnAndUnknownTypesError() throws {
    let json = """
        {"schemaVersion": 1, "extra": 1, "rules": [
          {"name": "A", "zome": "x", "trigger": {"fingers": 1, "gesture": {"type": "wiggle"}},
           "action": {"type": "none"}},
          {"name": "B", "trigger": {"fingers": 1, "gesture": {"type": "tap"}}, "action": {"type": "teleport"}}
        ]}
        """
    let loaded = try load(json)
    #expect(loaded.warnings.contains { $0.path == "extra" })
    #expect(loaded.warnings.contains { $0.field == "zome" })
    #expect(loaded.errors.contains { $0.message.contains("unknown gesture type \"wiggle\"") })
    #expect(loaded.errors.contains { $0.message.contains("unknown action type \"teleport\"") })
    #expect(loaded.config.rules.isEmpty)
}

@Test func missingSettingsKeysDefault() throws {
    let loaded = try load(
        #"{"schemaVersion": 1, "settings": {"haptics": false, "thresholds": {"tapMaxDuration": 0.25}}}"#)
    #expect(loaded.config.settings.haptics == false)
    #expect(loaded.config.settings.thresholds.tapMaxDuration == 0.25)
    #expect(loaded.config.settings.thresholds.swipeMinDistance == Thresholds().swipeMinDistance)
    #expect(loaded.config.settings.hud == HUDSettings())
}

@Test func fileLevelErrorsFailTheWholeFile() {
    #expect(throws: ConfigLoadError.self) { try load("{ not json") }
    #expect(throws: ConfigLoadError.self) { try load("[]") }
    #expect(throws: ConfigLoadError.newerSchema(found: 9, supported: 1)) { try load(#"{"schemaVersion": 9}"#) }
    #expect(throws: ConfigLoadError.self) { try load(#"{"schemaVersion": 1, "rules": {}}"#) }
}

@Test func migratorRunsStepsInOrder() throws {
    var root: [String: JSONValue] = ["schemaVersion": .number(1), "a": .number(0)]
    let steps: [ConfigMigrator.Step] = [
        (from: 1, migrate: { $0["a"] = .number(1) }), (from: 2, migrate: { $0["b"] = .bool(true) }),
    ]
    try ConfigMigrator.migrate(&root, from: 1, steps: steps, target: 3)
    #expect(root["a"] == .number(1) && root["b"] == .bool(true) && root["schemaVersion"] == .number(3))
    #expect(throws: (any Error).self) { try ConfigMigrator.migrate(&root, from: 0, steps: steps, target: 3) }
}

@Test func starterPackIsValidAndReadable() throws {
    let data = try StarterPack.data()
    let text = String(bytes: data, encoding: .utf8) ?? ""
    #expect(
        text.hasPrefix(
            "{\n  \"$schema\": \"https://neriat.github.io/magic-touch/schema/v1.json\",\n  \"schemaVersion\": 1,"))
    let loaded = try ConfigLoader.load(data: data)
    #expect(loaded.errors.isEmpty)
    #expect(loaded.warnings.isEmpty)
    #expect(loaded.config == StarterPack.config())
    #expect(loaded.config.rules.count == 11)
    #expect(loaded.config.rules.first { $0.name == "Middle Click" }?.enabled == true)
    let lookUp = SystemGesture(
        id: "TrackpadThreeFingerTapGesture", title: "Look up", enabled: true, fingers: 3, kind: .tap,
        suppressible: false, settingsPath: "Point & Click")
    let built = StarterPack.build(system: [lookUp])
    #expect(built.config.rules.first?.enabled == false)
    #expect(built.decisions.map(\.ruleName) == ["Middle Click"])
}

@Test func stableIDsAreVersion5() {
    let id = StableID.rule("Middle Click")
    #expect(id == StableID.rule("Middle Click"))
    #expect(id != StableID.zone("Middle Click"))
    #expect(id.uuidString.dropFirst(14).first == "5")
}

// MARK: - The store

@MainActor
private final class StoreFixture {
    let folder: URL
    let url: URL
    var updates: [ConfigUpdate] = []
    let store: ConfigStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "mt-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: "config.json")
        store = ConfigStore(url: url)
        store.onUpdate = { [weak self] in self?.updates.append($0) }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func write(_ text: String) throws {
        try Data(text.utf8).write(to: url)
    }

    /// Writes a new file and renames it over the config, like editors that save atomically.
    func replace(_ text: String) throws {
        let temporary = folder.appending(path: "edit.tmp")
        try Data(text.utf8).write(to: temporary)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }

    func waitForUpdates(_ count: Int) async {
        for _ in 0..<100 where updates.count < count { try? await Task.sleep(for: .milliseconds(20)) }
    }
}

private func rulesJSON(_ names: [String]) -> String {
    let rules = names.map {
        #"{"name": "\#($0)", "trigger": {"fingers": 3, "gesture": {"type": "tap"}}, "action": {"type": "none"}}"#
    }
    return #"{"schemaVersion": 1, "rules": [\#(rules.joined(separator: ","))]}"#
}

@Test @MainActor func storeCreatesTheDefaultConfigOnce() throws {
    let fixture = try StoreFixture()
    let first = fixture.store.load(defaultData: { try StarterPack.data() })
    #expect(first.createdDefault)
    #expect(first.snapshot?.config.rules.count == 11)
    try fixture.write(rulesJSON(["Mine"]))
    let second = fixture.store.load(defaultData: { try StarterPack.data() })
    #expect(!second.createdDefault)
    #expect(second.snapshot?.config.rules.map(\.name) == ["Mine"])
}

@Test @MainActor func liveReloadFollowsEditsIncludingRenameAndReplace() async throws {
    let fixture = try StoreFixture()
    try fixture.write(rulesJSON(["A"]))
    fixture.store.load()
    fixture.store.startWatching()
    defer { fixture.store.stopWatching() }

    try fixture.write(rulesJSON(["A", "B"]))
    await fixture.waitForUpdates(2)
    #expect(fixture.store.snapshot?.config.rules.map(\.name) == ["A", "B"])

    try fixture.replace(rulesJSON(["C"]))
    await fixture.waitForUpdates(3)
    #expect(fixture.store.snapshot?.config.rules.map(\.name) == ["C"])

    // The watch re-arms on the new file.
    try fixture.write(rulesJSON(["D"]))
    await fixture.waitForUpdates(4)
    #expect(fixture.store.snapshot?.config.rules.map(\.name) == ["D"])
}

@Test @MainActor func invalidEditKeepsTheLastValidConfig() async throws {
    let fixture = try StoreFixture()
    try fixture.write(rulesJSON(["A"]))
    fixture.store.load()
    fixture.store.startWatching()
    defer { fixture.store.stopWatching() }

    try fixture.write("{ broken")
    await fixture.waitForUpdates(2)
    let update = try #require(fixture.updates.last)
    #expect(update.error != nil)
    #expect(!update.changed)
    #expect(fixture.store.snapshot?.config.rules.map(\.name) == ["A"])
    #expect(fixture.store.lastError != nil)

    try fixture.write(rulesJSON(["B"]))
    await fixture.waitForUpdates(3)
    #expect(fixture.store.snapshot?.config.rules.map(\.name) == ["B"])
    #expect(fixture.store.lastError == nil)
}

@Test @MainActor func backupsKeepValidVersionsAndRecoverABrokenFile() throws {
    let fixture = try StoreFixture()
    try fixture.write(rulesJSON(["A"]))
    fixture.store.load()
    fixture.store.load()  // same content: no second backup
    #expect(fixture.store.backups().count == 1)
    try fixture.write(rulesJSON(["B"]))
    fixture.store.reload()
    #expect(fixture.store.backups().count == 2)

    // A fresh store that finds a broken file falls back to the newest backup, without touching the file.
    try fixture.write("{ broken")
    let fresh = ConfigStore(url: fixture.url)
    let update = fresh.load()
    #expect(update.error != nil)
    #expect(update.snapshot?.config.rules.map(\.name) == ["B"])
    if case .backup = update.snapshot?.source {} else { Issue.record("expected the backup source") }
    #expect(try String(contentsOf: fixture.url, encoding: .utf8) == "{ broken")
}

@Test @MainActor func readOnlyStoresNeverWrite() throws {
    let fixture = try StoreFixture()
    let store = ConfigStore(url: fixture.url, allowsWriting: false)
    let update = store.load(defaultData: { try StarterPack.data() })
    #expect(!update.createdDefault)
    #expect(update.error != nil)
    #expect(!FileManager.default.fileExists(atPath: fixture.url.path))
}
