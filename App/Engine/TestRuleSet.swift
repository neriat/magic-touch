import ConfigModel
import Foundation

/// The hard-coded rules the app runs until config persistence arrives in M4.
///
/// Every rule is a dry run with no action: recognitions are only logged.
enum TestRuleSet {
    static let profile = Profile(id: id(0xA1), name: "Default")
    static let rightEdge = Zone.preset(.rightEdge, id: id(0xE1))
    static let topLeft = Zone.preset(.topLeft, id: id(0xE2))

    /// The config the engine runs.
    static let config = MagicTouchConfig(
        zones: [rightEdge, topLeft],
        profiles: [profile],
        rules: [
            rule(0x01, "3-finger tap", fingers: 3, gesture: .tap),
            rule(0x02, "4-finger swipe up", fingers: 4, gesture: .swipe(direction: .up)),
            rule(0x03, "4-finger swipe down", fingers: 4, gesture: .swipe(direction: .down)),
            rule(0x04, "2-finger tap in Right Edge", fingers: 2, gesture: .tap, zone: rightEdge),
            rule(
                0x05, "1-finger long-press in Top-Left corner", fingers: 1,
                gesture: .longPress(repeatIntervalMs: nil), zone: topLeft),
        ])

    private static func rule(_ number: Int, _ name: String, fingers: Int, gesture: Gesture, zone: Zone? = nil) -> Rule {
        Rule(
            id: id(number), name: name, dryRun: true, profileID: profile.id,
            trigger: Trigger(fingers: fingers, zoneID: zone?.id, gesture: gesture))
    }

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", number)) ?? UUID()
    }
}
