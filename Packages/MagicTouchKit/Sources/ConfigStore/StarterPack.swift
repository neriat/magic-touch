import ConfigModel
import Foundation

/// The default config written on first launch (docs/01 §4).
public enum StarterPack {
    /// What the starter pack needs to know about the user's built-in gestures (docs/09 §4).
    public struct SystemGestures: Sendable, Hashable {
        /// "Look up & data detectors" is set to a 3-finger tap.
        public var threeFingerTapLookUp: Bool

        /// Creates the description.
        public init(threeFingerTapLookUp: Bool = false) {
            self.threeFingerTapLookUp = threeFingerTapLookUp
        }
    }

    /// The JSON Schema URL written to `"$schema"`.
    public static let schemaURL = "https://neriat.github.io/magic-touch/schema/v1.json"

    // swiftlint:disable function_body_length
    /// The starter config. Rules that duplicate an enabled built-in gesture are written disabled.
    public static func config(system: SystemGestures = SystemGestures()) -> MagicTouchConfig {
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
                "Middle Click", enabled: !system.threeFingerTapLookUp, fingers: 3, gesture: .tap,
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
    public static func data(system: SystemGestures = SystemGestures()) throws -> Data {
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
