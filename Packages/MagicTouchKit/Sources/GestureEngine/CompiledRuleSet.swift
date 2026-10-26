import ConfigModel
import Foundation

/// The recognizer family of a gesture.
public enum GestureKind: Sendable, Hashable {
    /// Tap.
    case tap
    /// Double-tap.
    case doubleTap
    /// Long-press, optionally repeating.
    case longPress(repeatInterval: Double?)
    /// Swipe.
    case swipe(Direction)
    /// Edge-swipe.
    case edgeSwipe(Edge, Direction)
    /// Slide along an axis (continuous).
    case slide(Axis, invert: Bool)
    /// Pinch, discrete or continuous.
    case pinch(PinchDirection, continuous: Bool)
    /// Rotate, discrete or continuous.
    case rotate(RotateDirection, continuous: Bool)
    /// Tip-tap: fingers rest, one more taps beside them.
    case tipTap(Side)
    /// A physical click (docs/04 §14).
    case click
    /// Two physical clicks.
    case doubleClick
    /// A physical click held down, optionally repeating.
    case longClick(repeatInterval: Double?)

    /// Whether the gesture steps (began, steps, ended) instead of firing once.
    public var isContinuous: Bool {
        switch self {
        case .slide: true
        case .pinch(_, let continuous), .rotate(_, let continuous): continuous
        default: false
        }
    }

    /// Tap-family gestures compare the trigger's fingers against the maximum count at lift
    /// (docs/04 §4).
    var isTapFamily: Bool {
        switch self {
        case .tap, .doubleTap: true
        default: false
        }
    }

    /// Click-family gestures are made of physical presses (docs/04 §14).
    var isClickFamily: Bool {
        switch self {
        case .click, .doubleClick, .longClick: true
        default: false
        }
    }

    /// Gestures that a physical press fails with `clicked`: a click is not a tap.
    var failsOnPress: Bool {
        switch self {
        case .tap, .doubleTap, .longPress, .tipTap: true
        default: false
        }
    }

    /// The specificity bonus of docs/04 §6.1.
    var specificity: Int {
        switch self {
        case .doubleTap, .doubleClick: 30
        case .edgeSwipe: 20
        case .longPress, .longClick: 15
        case .swipe(let direction): direction.isDiagonal ? 12 : 10
        case .tipTap: 25
        case .pinch, .rotate: 8
        case .slide: 5
        case .tap, .click: 1
        }
    }
}

/// One rule, ready for the engine: zone resolved, thresholds merged, score precomputed.
public struct CompiledRule: Sendable, Identifiable {
    /// The rule ID.
    public let id: UUID
    /// The rule's name.
    public let name: String
    /// The source rule.
    public let rule: Rule
    /// The rule's profile.
    public let profile: Profile
    /// The resolved zone, or `nil` for the Whole Pad.
    public let zone: Zone?
    /// The zone's bit in the session zone masks.
    let zoneIndex: Int?
    /// Global thresholds with the rule's overrides applied.
    public let thresholds: Thresholds
    /// The gesture family.
    public let kind: GestureKind
    /// The arbitration score (docs/04 §6.1).
    public let score: Int

    /// The trigger's finger count.
    public var fingers: Int { rule.trigger.fingers }

    /// The settled count at which the rule becomes a candidate: the trigger's fingers, or for a
    /// tip-tap the resting (anchor) fingers, one fewer.
    public var selectionFingers: Int {
        if case .tipTap = kind { return fingers - 1 }
        return fingers
    }
}

/// A rule that the engine skips, and why.
public struct InvalidRule: Sendable, Hashable, Identifiable {
    /// The rule ID.
    public let id: UUID
    /// The rule's name.
    public let name: String
    /// Why it is skipped.
    public let message: String
}

/// Rules precompiled for the engine (docs/04 §10): zones resolved, thresholds merged, rules
/// indexed by finger count and scores precomputed.
public struct CompiledRuleSet: Sendable {
    /// The most zones a rule set may reference (they are tracked in a 64-bit mask).
    public static let maxZones = 64

    /// The runnable rules.
    public let rules: [CompiledRule]
    /// Rules the engine skips.
    public let invalid: [InvalidRule]
    /// The zones; a zone's index is its bit in the session masks.
    public let zones: [Zone]
    /// The profiles.
    public let profiles: [Profile]
    /// The global thresholds.
    public let thresholds: Thresholds
    /// Whether palms are excluded from the finger count.
    public let palmRejection: Bool
    /// Ignore sessions that start this soon after a key press (seconds; 0 is off).
    public let ignoreAfterTyping: Double
    /// Rule indices by finger count (index 0 is unused).
    let rulesByFingers: [[Int]]

    /// A rule set with no rules and default settings.
    public static let empty = CompiledRuleSet(config: MagicTouchConfig())

    /// Compiles `config`.
    public init(config: MagicTouchConfig) {
        let zones = Array(config.zones.prefix(Self.maxZones))
        let zoneIndex = Dictionary(zones.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let profiles = Dictionary(config.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fallbackProfile =
            config.profiles.first { $0.name == "Default" }
            ?? Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000") ?? UUID(), name: "Default")

        var rules: [CompiledRule] = []
        var invalid: [InvalidRule] = []
        for rule in config.rules {
            switch Self.compile(
                rule, zones: zones, zoneIndex: zoneIndex,
                profile: profiles[rule.profileID] ?? fallbackProfile, settings: config.settings)
            {
            case .success(let compiled): rules.append(compiled)
            case .failure(let error): invalid.append(InvalidRule(id: rule.id, name: rule.name, message: error.message))
            }
        }
        var byFingers = Array(repeating: [Int](), count: 6)
        for (index, rule) in rules.enumerated() { byFingers[rule.selectionFingers].append(index) }

        self.rules = rules
        self.invalid = invalid
        self.zones = zones
        self.profiles = config.profiles
        self.thresholds = config.settings.thresholds
        self.palmRejection = config.settings.palmRejection
        self.ignoreAfterTyping = Double(max(0, config.settings.ignoreAfterTypingMs)) / 1000
        self.rulesByFingers = byFingers
    }

    private struct CompileError: Error {
        let message: String
    }

    private static func compile(
        _ rule: Rule, zones: [Zone], zoneIndex: [UUID: Int], profile: Profile, settings: Settings
    ) -> Result<CompiledRule, CompileError> {
        let trigger = rule.trigger
        guard (1...5).contains(trigger.fingers) else {
            return .failure(CompileError(message: "fingers must be 1–5"))
        }
        var index: Int?
        if let zoneID = trigger.zoneID {
            guard let found = zoneIndex[zoneID] else { return .failure(CompileError(message: "zone not found")) }
            index = found
        }
        guard let kind = kind(of: trigger.gesture) else {
            return .failure(CompileError(message: "\(trigger.gesture.typeName) is not supported yet"))
        }
        if case .tipTap = kind, trigger.fingers < 2 {
            return .failure(CompileError(message: "a tip-tap needs at least 2 fingers (the resting ones plus the tap)"))
        }
        let zone = index.map { zones[$0] }
        var area = zone?.rect.area ?? 1
        if case .edgeSwipe = kind { area = 1 }  // edge-swipe ignores the zone
        let priority = min(max(rule.priority, -10), 10)
        let score =
            priority * 1_000_000 + (profile.scope.isAppSpecific ? 100_000 : 0)
            + Int(((1 - min(max(area, 0), 1)) * 10_000).rounded()) + kind.specificity
        let thresholds = trigger.thresholds?.applied(to: settings.thresholds) ?? settings.thresholds
        return .success(
            CompiledRule(
                id: rule.id, name: rule.name, rule: rule, profile: profile, zone: zone, zoneIndex: index,
                thresholds: thresholds, kind: kind, score: score))
    }

    /// The recognizer family of a gesture, or `nil` if this version does not recognize it yet.
    static func kind(of gesture: Gesture) -> GestureKind? {  // swiftlint:disable:this cyclomatic_complexity
        switch gesture {
        case .tap: .tap
        case .doubleTap: .doubleTap
        case .longPress(let repeatIntervalMs): .longPress(repeatInterval: repeatIntervalMs.map { Double($0) / 1000 })
        case .swipe(let direction): .swipe(direction)
        case .edgeSwipe(let edge, let direction): .edgeSwipe(edge, direction)
        case .slide(let axis, let invert): .slide(axis, invert: invert)
        case .pinch(let direction, let continuous): .pinch(direction, continuous: continuous)
        case .rotate(let direction, let continuous): .rotate(direction, continuous: continuous)
        case .tipTap(let side): .tipTap(side)
        case .click: .click
        case .doubleClick: .doubleClick
        case .longClick(let repeatIntervalMs): .longClick(repeatInterval: repeatIntervalMs.map { Double($0) / 1000 })
        case .unsupported: nil
        }
    }
}
