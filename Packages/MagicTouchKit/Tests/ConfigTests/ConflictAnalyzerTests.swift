import ConfigModel
import ConfigStore
import Foundation
import Testing

/// Table tests for `ConflictAnalyzer` (docs/04 §9, docs/09 §4).
@Suite("ConflictAnalyzer")
struct ConflictAnalyzerTests {
    static let profile = Profile(id: UUID(), name: "Default")
    static let safari = Profile(id: UUID(), name: "Safari", scope: .apps(include: ["com.apple.Safari"]))
    static let mail = Profile(id: UUID(), name: "Mail", scope: .apps(include: ["com.apple.mail"]))
    static let rightEdge = Zone.preset(.rightEdge)
    static let leftEdge = Zone.preset(.leftEdge)
    static let topRight = Zone.preset(.topRight)

    static func rule(
        _ name: String, _ fingers: Int, _ gesture: Gesture, zone: Zone? = nil, profile: Profile = profile,
        enabled: Bool = true
    ) -> Rule {
        Rule(
            name: name, enabled: enabled, profileID: profile.id,
            trigger: Trigger(fingers: fingers, zoneID: zone?.id, gesture: gesture))
    }

    static func analyze(_ rules: [Rule], system: [SystemGesture] = []) -> [Conflict] {
        ConflictAnalyzer.analyze(
            MagicTouchConfig(
                zones: [rightEdge, leftEdge, topRight], profiles: [profile, safari, mail], rules: rules),
            systemGestures: system)
    }

    static func builtIn(
        _ id: String, fingers: Int, kind: SystemGesture.Kind, suppressible: Bool = false, enabled: Bool = true
    ) -> SystemGesture {
        SystemGesture(
            id: id, title: id, enabled: enabled, fingers: fingers, kind: kind, suppressible: suppressible,
            settingsPath: "System Settings ▸ Trackpad")
    }

    /// One row: the rules, the built-ins, and the expected (kind, severity, rule) findings.
    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        let rules: [Rule]
        let system: [SystemGesture]
        let expected: [Expectation]
        var testDescription: String { name }
    }

    struct Expectation: Hashable, Sendable {
        let kind: Conflict.Kind
        let severity: ConfigIssue.Severity
        let rule: String
    }

    static let swipeUp = Gesture.swipe(direction: .up)
    static let slideV = Gesture.slide(axis: .vertical, invert: false)

    static let cases: [Case] = [
        Case(
            name: "1-finger click on the Whole Pad", rules: [rule("Click", 1, .click)], system: [],
            expected: [.init(kind: .oneFingerWholePad, severity: .error, rule: "Click")]),
        Case(
            name: "1-finger long click in a zone is fine",
            rules: [rule("Hold", 1, .longClick(repeatIntervalMs: nil), zone: topRight)], system: [], expected: []),
        Case(
            name: "2-finger double-click on the Whole Pad", rules: [rule("Double", 2, .doubleClick)], system: [],
            expected: [.init(kind: .twoFingerClickWholePad, severity: .warning, rule: "Double")]),
        Case(
            name: "click and double-click pair", rules: [rule("Click", 3, .click), rule("Double", 3, .doubleClick)],
            system: [], expected: [.init(kind: .clickDoubleClickPair, severity: .info, rule: "Click")]),
        Case(
            name: "tap and click on the same fingers don't conflict",
            rules: [rule("Tap", 3, .tap), rule("Click", 3, .click)], system: [], expected: []),
        Case(
            name: "identical trigger and scope", rules: [rule("A", 3, .tap), rule("B", 3, .tap)], system: [],
            expected: [.init(kind: .identicalTrigger, severity: .error, rule: "B")]),
        Case(
            name: "identical trigger in different app profiles is fine",
            rules: [rule("A", 3, .tap, profile: safari), rule("B", 3, .tap, profile: mail)], system: [], expected: []),
        Case(
            name: "disabled rules are ignored", rules: [rule("A", 3, .tap), rule("B", 3, .tap, enabled: false)],
            system: [], expected: []),
        Case(
            name: "swipe up and slide vertical in overlapping zones",
            rules: [rule("Swipe", 2, swipeUp, zone: rightEdge), rule("Slide", 2, slideV, zone: topRight)], system: [],
            expected: [.init(kind: .overlappingGestures, severity: .warning, rule: "Slide")]),
        Case(
            name: "swipe and slide in separate zones",
            rules: [rule("Swipe", 2, swipeUp, zone: leftEdge), rule("Slide", 2, slideV, zone: rightEdge)], system: [],
            expected: []),
        Case(
            name: "swipe left and slide vertical do not compete",
            rules: [
                rule("Swipe", 3, .swipe(direction: .left), zone: rightEdge), rule("Slide", 3, slideV, zone: rightEdge),
            ],
            system: [], expected: []),
        Case(
            name: "tap and double-tap pair",
            rules: [rule("Tap", 3, .tap, zone: rightEdge), rule("Double", 3, .doubleTap, zone: rightEdge)], system: [],
            expected: [.init(kind: .tapDoubleTapPair, severity: .info, rule: "Tap")]),
        Case(
            name: "duplicates Mission Control (not suppressible)", rules: [rule("MC", 4, swipeUp)],
            system: [builtIn("TrackpadFourFingerVertSwipeGesture", fingers: 4, kind: .swipeVertical)],
            expected: [.init(kind: .duplicatesBuiltIn, severity: .warning, rule: "MC")]),
        Case(
            name: "built-in that is off", rules: [rule("MC", 4, swipeUp)],
            system: [builtIn("TrackpadFourFingerVertSwipeGesture", fingers: 4, kind: .swipeVertical, enabled: false)],
            expected: []),
        Case(
            name: "Look up and a 3-finger tap", rules: [rule("Middle", 3, .tap)],
            system: [builtIn("TrackpadThreeFingerTapGesture", fingers: 3, kind: .tap)],
            expected: [.init(kind: .duplicatesBuiltIn, severity: .warning, rule: "Middle")]),
        Case(
            name: "pinch is suppressible", rules: [rule("Zoom", 2, .pinch(direction: .outward, continuous: false))],
            system: [builtIn("TrackpadPinch", fingers: 2, kind: .pinch, suppressible: true)],
            expected: [.init(kind: .duplicatesBuiltIn, severity: .info, rule: "Zoom")]),
        Case(
            name: "three-finger drag catches any 3-finger slide", rules: [rule("Slide", 3, slideV, zone: rightEdge)],
            system: [builtIn("TrackpadThreeFingerDrag", fingers: 3, kind: .drag)],
            expected: [.init(kind: .duplicatesBuiltIn, severity: .warning, rule: "Slide")]),
        Case(
            name: "Notification Center edge swipe",
            rules: [rule("NC", 2, .edgeSwipe(edge: .right, direction: .left))],
            system: [builtIn("TrackpadTwoFingerFromRightEdgeSwipeGesture", fingers: 2, kind: .edgeSwipeFromRight)],
            expected: [.init(kind: .duplicatesBuiltIn, severity: .warning, rule: "NC")]),
        Case(
            name: "2-finger swipe on the Whole Pad", rules: [rule("Swipe", 2, swipeUp)], system: [],
            expected: [.init(kind: .twoFingerWholePad, severity: .warning, rule: "Swipe")]),
        Case(
            name: "2-finger tap on the Whole Pad is fine", rules: [rule("Tap", 2, .tap)], system: [], expected: []),
        Case(
            name: "1-finger long-press on the Whole Pad", rules: [rule("Hold", 1, .longPress(repeatIntervalMs: nil))],
            system: [], expected: [.init(kind: .oneFingerWholePad, severity: .error, rule: "Hold")]),
        Case(
            name: "1-finger long-press in a zone is fine",
            rules: [rule("Hold", 1, .longPress(repeatIntervalMs: nil), zone: topRight)], system: [], expected: []),
    ]

    @Test(arguments: cases)
    func table(_ row: Case) {
        let found = Set(
            Self.analyze(row.rules, system: row.system).map {
                Expectation(kind: $0.kind, severity: $0.severity, rule: $0.ruleName)
            })
        #expect(found == Set(row.expected))
    }

    @Test func messagesNameTheBuiltInAndTheFix() {
        let lookUp = SystemGesture(
            id: "TrackpadThreeFingerTapGesture", title: "Look up & data detectors (tap with three fingers)",
            enabled: true, fingers: 3, kind: .tap, suppressible: false,
            settingsPath: "System Settings ▸ Trackpad ▸ Point & Click")
        let conflict = ConflictAnalyzer.builtIn(Self.rule("Middle Click", 3, .tap), systemGestures: [lookUp]).first
        #expect(
            conflict?.description
                == "⚠ \"Middle Click\": duplicates built-in \"Look up & data detectors (tap with three fingers)\". "
                + "Turn it off in System Settings ▸ Trackpad ▸ Point & Click (Magic Touch can't suppress it; both "
                + "would act)")
    }

    @Test func starterPackOnDefaultSettingsHasNoConflicts() {
        let defaults = [
            Self.builtIn("TrackpadFourFingerVertSwipeGesture", fingers: 4, kind: .swipeVertical),
            Self.builtIn("TrackpadFourFingerHorizSwipeGesture", fingers: 4, kind: .swipeHorizontal),
            Self.builtIn("TrackpadPinch", fingers: 2, kind: .pinch, suppressible: true),
        ]
        let built = StarterPack.build(system: defaults)
        #expect(built.decisions.isEmpty)
        #expect(ConflictAnalyzer.analyze(built.config, systemGestures: defaults).isEmpty)
        #expect(built.config.rules.first { $0.name == "Volume Strip" }?.enabled == true)
    }
}
