import ConfigModel
import Foundation

/// One finding of ``ConflictAnalyzer``.
public struct Conflict: Sendable, Hashable, CustomStringConvertible {
    /// What kind of conflict it is (docs/04 §9).
    public enum Kind: String, Sendable, Hashable, Codable {
        /// Two rules with the identical trigger and scope.
        case identicalTrigger
        /// Overlapping zones, same fingers, gestures that exclude each other.
        case overlappingGestures
        /// A tap and a double-tap on the same fingers and zone (the tap waits).
        case tapDoubleTapPair
        /// A click and a double-click on the same fingers and zone (the click waits).
        case clickDoubleClickPair
        /// The rule duplicates a built-in macOS gesture that is on.
        case duplicatesBuiltIn
        /// A 2-finger movement rule on the Whole Pad (breaks scrolling).
        case twoFingerWholePad
        /// A 1-finger rule on the Whole Pad (breaks pointing, or clicking).
        case oneFingerWholePad
        /// A 2-finger click rule on the Whole Pad (replaces the secondary click).
        case twoFingerClickWholePad
    }

    /// How bad it is.
    public var severity: ConfigIssue.Severity
    /// What kind of conflict it is.
    public var kind: Kind
    /// The rule the finding is about.
    public var ruleID: UUID
    /// That rule's name.
    public var ruleName: String
    /// The other rule, for rule-against-rule findings.
    public var otherRuleID: UUID?
    /// The built-in gesture, for ``Kind/duplicatesBuiltIn``.
    public var systemGesture: SystemGesture?
    /// What is wrong, such as `duplicates built-in "Look up …". Turn it off in …`.
    public var message: String

    /// `⚠ "Rule": message`.
    public var description: String {
        let mark =
            switch severity {
            case .error: "✘"
            case .warning: "⚠"
            case .info: "ℹ"
            }
        return "\(mark) \"\(ruleName)\": \(message)"
    }
}

/// Static conflict analysis (docs/04 §9): rules against each other and against the built-in
/// gestures that are on (docs/09 §4). Used by `mtctl validate`, `mtctl doctor`, the log and the
/// Starter Pack. Only enabled rules are analysed.
public enum ConflictAnalyzer {
    /// Every conflict in `config`, in rule order.
    public static func analyze(_ config: MagicTouchConfig, systemGestures: [SystemGesture]) -> [Conflict] {
        let profiles = Dictionary(config.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let zones = Dictionary(config.zones.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rules = config.rules.filter(\.enabled)
        var conflicts: [Conflict] = []
        for (index, rule) in rules.enumerated() {
            conflicts += wholePad(rule)
            conflicts += builtIn(rule, systemGestures: systemGestures)
            for other in rules[(index + 1)...] {
                guard rule.trigger.fingers == other.trigger.fingers,
                    scopesOverlap(profiles[rule.profileID]?.scope, profiles[other.profileID]?.scope)
                else { continue }
                conflicts += pair(rule, other, zones: zones, sameProfile: rule.profileID == other.profileID)
            }
        }
        return conflicts
    }

    /// The built-in gestures that `rule` duplicates (docs/09 §4).
    public static func builtIn(_ rule: Rule, systemGestures: [SystemGesture]) -> [Conflict] {
        systemGestures.filter { $0.enabled && $0.fingers == rule.trigger.fingers && duplicates($0.kind, rule) }
            .map { system in
                let message =
                    system.suppressible
                    ? "overlaps built-in \"\(system.title)\"; Magic Touch suppresses it while this rule owns the "
                        + "gesture (\(system.settingsPath))"
                    : "duplicates built-in \"\(system.title)\". Turn it off in \(system.settingsPath) "
                        + "(Magic Touch can't suppress it; both would act)"
                return Conflict(
                    severity: system.suppressible ? .info : .warning, kind: .duplicatesBuiltIn, ruleID: rule.id,
                    ruleName: rule.name, systemGesture: system, message: message)
            }
    }

    /// Whether a rule's gesture is the same motion as a built-in gesture of the same fingers.
    static func duplicates(_ kind: SystemGesture.Kind, _ rule: Rule) -> Bool {
        let gesture = rule.trigger.gesture
        switch (kind, gesture) {
        case (.tap, .tap), (.doubleTap, .doubleTap), (.pinch, .pinch), (.rotate, .rotate): return true
        case (.drag, .swipe), (.drag, .slide), (.drag, .edgeSwipe): return true
        case (.swipeVertical, _): return axis(of: gesture).contains(.vertical)
        case (.swipeHorizontal, _): return axis(of: gesture).contains(.horizontal)
        case (.edgeSwipeFromRight, .edgeSwipe(let edge, _)): return edge == .right
        default: return false
        }
    }

    /// The axes a movement gesture uses (diagonal swipes use both).
    static func axis(of gesture: Gesture) -> Set<Axis> {
        switch gesture {
        case .slide(let axis, _): return [axis]
        case .swipe(let direction), .edgeSwipe(_, let direction):
            switch direction {
            case .up, .down: return [.vertical]
            case .left, .right: return [.horizontal]
            default: return [.vertical, .horizontal]
            }
        default: return []
        }
    }

    private static func wholePad(_ rule: Rule) -> [Conflict] {
        guard rule.trigger.zoneID == nil else { return [] }
        let gesture = rule.trigger.gesture
        switch (rule.trigger.fingers, gesture) {
        case (1, .tap), (1, .doubleTap), (1, .longPress), (1, .swipe), (1, .slide):
            return [
                Conflict(
                    severity: .error, kind: .oneFingerWholePad, ruleID: rule.id, ruleName: rule.name,
                    message: "a 1-finger \(gesture.typeName) on the Whole Pad breaks normal pointing; put it in a zone")
            ]
        case (1, .click), (1, .doubleClick), (1, .longClick):
            return [
                Conflict(
                    severity: .error, kind: .oneFingerWholePad, ruleID: rule.id, ruleName: rule.name,
                    message: "a 1-finger \(gesture.typeName) on the Whole Pad takes every normal click; "
                        + "put it in a zone")
            ]
        case (2, .click), (2, .doubleClick), (2, .longClick):
            return [
                Conflict(
                    severity: .warning, kind: .twoFingerClickWholePad, ruleID: rule.id, ruleName: rule.name,
                    message: "a 2-finger \(gesture.typeName) on the Whole Pad replaces the secondary click "
                        + "everywhere; put it in a zone")
            ]
        case (2, .swipe), (2, .slide):
            return [
                Conflict(
                    severity: .warning, kind: .twoFingerWholePad, ruleID: rule.id, ruleName: rule.name,
                    message: "a 2-finger \(gesture.typeName) on the Whole Pad breaks two-finger scrolling "
                        + "everywhere; put it in a zone")
            ]
        default:
            return []
        }
    }

    private static func pair(_ rule: Rule, _ other: Rule, zones: [UUID: Zone], sameProfile: Bool) -> [Conflict] {
        let lhs = rule.trigger
        let rhs = other.trigger
        if sameProfile && lhs.zoneID == rhs.zoneID && lhs.zoneMode == rhs.zoneMode && lhs.gesture == rhs.gesture {
            let winner = rule.priority >= other.priority ? rule.name : other.name
            return [
                Conflict(
                    severity: .error, kind: .identicalTrigger, ruleID: other.id, ruleName: other.name,
                    otherRuleID: rule.id,
                    message: "same trigger as \"\(rule.name)\"; only one fires (\"\(winner)\", by priority, then "
                        + "rule order)")
            ]
        }
        if lhs.zoneID == rhs.zoneID, isTapDoubleTap(lhs.gesture, rhs.gesture) {
            let tap = lhs.gesture == .tap ? rule : other
            let double = lhs.gesture == .tap ? other : rule
            return [
                Conflict(
                    severity: .info, kind: .tapDoubleTapPair, ruleID: tap.id, ruleName: tap.name,
                    otherRuleID: double.id,
                    message: "waits up to the double-tap interval (300 ms by default) for a possible "
                        + "\"\(double.name)\" before it fires")
            ]
        }
        if lhs.zoneID == rhs.zoneID, isClickDoubleClick(lhs.gesture, rhs.gesture) {
            let click = lhs.gesture == .click ? rule : other
            let double = lhs.gesture == .click ? other : rule
            return [
                Conflict(
                    severity: .info, kind: .clickDoubleClickPair, ruleID: click.id, ruleName: click.name,
                    otherRuleID: double.id,
                    message: "waits up to the double-click interval (350 ms by default) for a possible "
                        + "\"\(double.name)\" before it fires")
            ]
        }
        guard zonesOverlap(lhs.zoneID.flatMap { zones[$0] }, rhs.zoneID.flatMap { zones[$0] }),
            exclusive(lhs.gesture, rhs.gesture)
        else { return [] }
        return [
            Conflict(
                severity: .warning, kind: .overlappingGestures, ruleID: other.id, ruleName: other.name,
                otherRuleID: rule.id,
                message: "competes with \"\(rule.name)\" (\(describe(rhs.gesture)) vs \(describe(lhs.gesture)) in "
                    + "overlapping zones); at runtime the more specific rule wins")
        ]
    }

    private static func isTapDoubleTap(_ lhs: Gesture, _ rhs: Gesture) -> Bool {
        (lhs == .tap && rhs == .doubleTap) || (lhs == .doubleTap && rhs == .tap)
    }

    private static func isClickDoubleClick(_ lhs: Gesture, _ rhs: Gesture) -> Bool {
        (lhs == .click && rhs == .doubleClick) || (lhs == .doubleClick && rhs == .click)
    }

    /// Movement gestures along a shared axis, where one excludes the other: a swipe against a
    /// slide, or two slides.
    private static func exclusive(_ lhs: Gesture, _ rhs: Gesture) -> Bool {
        let shared = !axis(of: lhs).isDisjoint(with: axis(of: rhs))
        switch (lhs, rhs) {
        case (.slide, .slide), (.slide, .swipe), (.swipe, .slide), (.slide, .edgeSwipe), (.edgeSwipe, .slide):
            return shared
        default:
            return false
        }
    }

    private static func describe(_ gesture: Gesture) -> String {
        switch gesture {
        case .swipe(let direction): "swipe \(direction.rawValue)"
        case .edgeSwipe(let edge, let direction): "edge-swipe from \(edge.rawValue) \(direction.rawValue)"
        case .slide(let axis, _): "slide \(axis.rawValue)"
        default: gesture.typeName
        }
    }

    /// Whether two zones share some area (`nil` is the Whole Pad).
    static func zonesOverlap(_ lhs: Zone?, _ rhs: Zone?) -> Bool {
        guard let lhs, let rhs else { return true }
        let width = min(lhs.rect.maxX, rhs.rect.maxX) - max(lhs.rect.x, rhs.rect.x)
        let height = min(lhs.rect.maxY, rhs.rect.maxY) - max(lhs.rect.y, rhs.rect.y)
        return width > 1e-9 && height > 1e-9
    }

    /// Whether two profile scopes can be active for the same app.
    static func scopesOverlap(_ lhs: Profile.Scope?, _ rhs: Profile.Scope?) -> Bool {
        switch (lhs, rhs) {
        case (.apps(let left), .apps(let right)): !Set(left).isDisjoint(with: right)
        case (.disableIn, _), (_, .disableIn): false
        default: true
        }
    }
}
