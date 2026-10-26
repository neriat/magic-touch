import ConfigModel
import Foundation

/// Why a recognizer failed (docs/04 §5). Printed by `mtctl` and logged, so every case has a plain
/// description.
///
/// Distances are in normalized short-axis units (0.03 = 3% of the pad's shorter side) and times
/// in seconds.
public enum FailReason: Sendable, Hashable {
    /// What a ``tooShort(actual:needed:unit:)`` value measures.
    public enum Unit: Sendable, Hashable {
        /// Seconds.
        case seconds
        /// Normalized short-axis distance (or a spread ratio change).
        case distance
        /// Degrees of rotation.
        case degrees
    }

    /// The gesture took longer than allowed.
    case tooSlow(actual: Double, limit: Double)
    /// The gesture did not last or travel long enough.
    case tooShort(actual: Double, needed: Double, unit: Unit)
    /// The fingers moved more than a still gesture allows.
    case movedTooMuch(actual: Double, limit: Double)
    /// The movement went the wrong way.
    case wrongDirection(actual: Direction, expected: Direction)
    /// The settled finger count changed.
    case fingerCountChanged(from: Int, to: Int)
    /// A contact left a `.stay` zone.
    case leftZone
    /// Another rule won the session.
    case lostToHigherPriority(UUID)
    /// The fingers lifted before the gesture could finish.
    case interruptedByLift
    /// The motion went the other way or along the other axis (slide, pinch, rotate, tip-tap),
    /// such as `actual: "pinch in", expected: "pinch out"`.
    case wrongMotion(actual: String, expected: String)
    /// The session ended without a physical press, so a click gesture had nothing to recognize.
    case notClicked
    /// The pad was pressed, which is not a tap (tap, double-tap, long-press, tip-tap).
    case clicked

    /// A plain-English description, such as "moved 6% > 3%".
    public var summary: String {
        switch self {
        case .tooSlow(let actual, let limit):
            "took \(Self.milliseconds(actual)) > \(Self.milliseconds(limit))"
        case .tooShort(let actual, let needed, .seconds):
            "held \(Self.milliseconds(actual)) < \(Self.milliseconds(needed))"
        case .tooShort(let actual, let needed, .distance):
            "moved \(Self.percent(actual)) < \(Self.percent(needed))"
        case .tooShort(let actual, let needed, .degrees):
            "turned \(Int(actual.rounded()))° < \(Int(needed.rounded()))°"
        case .movedTooMuch(let actual, let limit):
            "moved \(Self.percent(actual)) > \(Self.percent(limit))"
        case .wrongDirection(let actual, let expected):
            "wrong direction (\(actual.symbol) vs \(expected.symbol))"
        case .fingerCountChanged(let from, let to):
            "finger count changed \(from) → \(to)"
        case .leftZone:
            "left the zone"
        case .lostToHigherPriority:
            "lost to a higher-priority rule"
        case .interruptedByLift:
            "fingers lifted too early"
        case .wrongMotion(let actual, let expected):
            "wrong motion (\(actual) vs \(expected))"
        case .notClicked:
            "the pad was not clicked"
        case .clicked:
            "the pad was clicked"
        }
    }

    /// The case name, such as `movedTooMuch`, for logs.
    public var code: String {
        switch self {
        case .tooSlow: "tooSlow"
        case .tooShort: "tooShort"
        case .movedTooMuch: "movedTooMuch"
        case .wrongDirection: "wrongDirection"
        case .fingerCountChanged: "fingerCountChanged"
        case .leftZone: "leftZone"
        case .lostToHigherPriority: "lostToHigherPriority"
        case .interruptedByLift: "interruptedByLift"
        case .wrongMotion: "wrongMotion"
        case .notClicked: "notClicked"
        case .clicked: "clicked"
        }
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    static func milliseconds(_ seconds: Double) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}

/// Why a rule was not a candidate for a session (docs/08 §3, "NOT CANDIDATES").
public enum ExclusionReason: Sendable, Hashable {
    /// The global switch is off or Magic Touch is paused.
    case engineDisabled
    /// The rule is turned off.
    case ruleDisabled
    /// The rule's profile is turned off.
    case profileDisabled(profile: String)
    /// The profile's scope does not include the frontmost app.
    case profileNotActive(profile: String)
    /// A "disable in these apps" profile matches the frontmost app.
    case disabledInApp(bundleID: String)
    /// An app-specific rule with the identical trigger replaces this global rule.
    case shadowed(by: UUID)
    /// The rule cannot run, for example because its zone does not exist.
    case invalid(String)
    /// The session started during the "ignore after typing" window.
    case ignoredAfterTyping
    /// The settled finger count is different.
    case fingers(expected: Int, actual: Int)
    /// A contact started outside the zone (`.start` and `.stay` modes).
    case startedOutsideZone(zone: String)
    /// The centroid was outside the zone when the fingers settled (`.centroid` mode).
    case centroidOutsideZone(zone: String)
    /// An edge-swipe's contacts did not all start in the edge band.
    case notAtEdge(Edge)

    /// A plain-English description, such as "fingers 2 ≠ 3".
    public var summary: String {
        switch self {
        case .engineDisabled: "Magic Touch is off or paused"
        case .ruleDisabled: "rule is off"
        case .profileDisabled(let profile): "profile \(profile) is off"
        case .profileNotActive(let profile): "profile \(profile) not active"
        case .disabledInApp(let bundleID): "gestures disabled in \(bundleID)"
        case .shadowed: "replaced by an app-specific rule"
        case .invalid(let message): "invalid: \(message)"
        case .ignoredAfterTyping: "ignored right after typing"
        case .fingers(let expected, let actual): "fingers \(actual) ≠ \(expected)"
        case .startedOutsideZone(let zone): "zone: started outside \(zone)"
        case .centroidOutsideZone(let zone): "zone: centroid outside \(zone)"
        case .notAtEdge(let edge): "did not start at the \(edge.rawValue) edge"
        }
    }
}

/// The state of one recognizer (docs/04 §5).
public enum RecognizerState: Sendable, Hashable {
    /// Still evaluating.
    case possible
    /// A continuous gesture began.
    case began
    /// A continuous gesture changed.
    case changed
    /// A discrete gesture fired.
    case recognized
    /// A continuous gesture ended.
    case ended
    /// The gesture cannot happen in this session.
    case failed(FailReason)

    /// Whether the recognizer can still produce output.
    public var isActive: Bool {
        switch self {
        case .possible, .began, .changed, .recognized: true
        case .ended, .failed: false
        }
    }
}
