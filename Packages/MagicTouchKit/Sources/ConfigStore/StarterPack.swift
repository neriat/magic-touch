import ConfigModel
import Foundation

/// The default config written on first launch (docs/01 §4).
public enum StarterPack {
    /// A Starter Pack rule that was written disabled because it duplicates a built-in gesture
    /// that is on (docs/01 §4).
    public struct Decision: Sendable, Hashable {
        /// The rule's name.
        public var ruleName: String
        /// Why it is off, with the fix.
        public var reason: String
    }

    /// The JSON Schema URL written to `"$schema"`.
    public static let schemaURL = "https://neriat.github.io/magic-touch/schema/v1.json"

    /// The starter config. Rules that duplicate an enabled built-in gesture that Magic Touch
    /// can't suppress are written disabled (`ConflictAnalyzer`, docs/09 §4).
    public static func config(system: [SystemGesture] = []) -> MagicTouchConfig {
        build(system: system).config
    }

    /// The starter config and the rules it turned off because of the built-in gestures.
    public static func build(system: [SystemGesture]) -> (config: MagicTouchConfig, decisions: [Decision]) {
        var config = defaults()
        var decisions: [Decision] = []
        for index in config.rules.indices where config.rules[index].enabled {
            let duplicates = ConflictAnalyzer.builtIn(config.rules[index], systemGestures: system)
                .filter { $0.severity == .warning }
            guard let first = duplicates.first else { continue }
            config.rules[index].enabled = false
            decisions.append(Decision(ruleName: config.rules[index].name, reason: first.message))
        }
        return (config, decisions)
    }

    // swiftlint:disable function_body_length
    /// The starter rules, before the built-in gestures are considered.
    private static func defaults() -> MagicTouchConfig {
        let profile = Profile(
            id: StableID.profile(ConfigLoader.defaultProfileName), name: ConfigLoader.defaultProfileName)
        let rightEdge = Zone.preset(.rightEdge, id: StableID.zone(ZonePreset.rightEdge.defaultName))
        let leftEdge = Zone.preset(.leftEdge, id: StableID.zone(ZonePreset.leftEdge.defaultName))
        let topEdge = Zone.preset(.topEdge, id: StableID.zone(ZonePreset.topEdge.defaultName))

        func rule(
            _ name: String, enabled: Bool, fingers: Int, zone: Zone? = nil, gesture: Gesture, action: Action,
            thresholds: ThresholdOverrides? = nil
        ) -> Rule {
            Rule(
                id: StableID.rule(name), name: name, enabled: enabled, profileID: profile.id,
                trigger: Trigger(fingers: fingers, zoneID: zone?.id, gesture: gesture, thresholds: thresholds),
                action: action)
        }
        var stripStep = ThresholdOverrides()
        stripStep.slideStep = 0.04

        let rules = [
            rule(
                "Middle Click", enabled: true, fingers: 3, gesture: .tap,
                action: .mouseClick(button: .middle, count: 1, modifiers: [])),
            rule(
                "Volume Strip", enabled: true, fingers: 2, zone: rightEdge,
                gesture: .slide(axis: .vertical, invert: false),
                action: .adjust(target: .volume, fine: false, invert: false), thresholds: stripStep),
            rule(
                "Brightness Strip", enabled: false, fingers: 2, zone: leftEdge,
                gesture: .slide(axis: .vertical, invert: false),
                action: .adjust(target: .brightness, fine: false, invert: false), thresholds: stripStep),
            rule(
                "Launch Terminal", enabled: false, fingers: 2, zone: leftEdge, gesture: .swipe(direction: .up),
                action: .openApp(bundleID: "com.apple.Terminal", toggle: true)),
            rule(
                "Mission Control", enabled: false, fingers: 4, gesture: .swipe(direction: .up),
                action: .system(command: .missionControl)),
            rule(
                "App Exposé", enabled: false, fingers: 4, gesture: .swipe(direction: .down),
                action: .system(command: .appExpose)),
            rule(
                "Next Space", enabled: false, fingers: 4, gesture: .swipe(direction: .left),
                action: .system(command: .nextSpace)),
            rule(
                "Previous Space", enabled: false, fingers: 4, gesture: .swipe(direction: .right),
                action: .system(command: .previousSpace)),
            rule(
                "Close Tab", enabled: false, fingers: 3, zone: topEdge, gesture: .swipe(direction: .down),
                action: .keyShortcut(keyCode: 13, modifiers: [.cmd], display: "⌘W")),
            rule(
                "Back", enabled: false, fingers: 2, gesture: .tipTap(side: .left),
                action: .mouseClick(button: .back, count: 1, modifiers: [])),
            rule(
                "Forward", enabled: false, fingers: 2, gesture: .tipTap(side: .right),
                action: .mouseClick(button: .forward, count: 1, modifiers: [])),
        ]
        return MagicTouchConfig(
            settings: Settings(), zones: [rightEdge, leftEdge, topEdge], profiles: [profile], rules: rules)
    }
    // swiftlint:enable function_body_length

    /// The starter config as file data.
    public static func data(system: [SystemGesture] = []) throws -> Data {
        try ConfigWriter.encode(config(system: system))
    }
}

/// Writes configs in the verbose, explicit form (docs/06 §6), with `"$schema"` first and keys in
/// a readable order.
public enum ConfigWriter {
    /// Encodes `config` as readable JSON.
    public static func encode(_ config: MagicTouchConfig) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any] ?? [:]
        object["$schema"] = StarterPack.schemaURL
        return try ReadableJSON.format(JSONSerialization.data(withJSONObject: object))
    }
}
