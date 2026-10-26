import ConfigModel
import Foundation

/// One global threshold on the Settings ▸ Gestures screen (docs/07 §6, docs/04 §5.1): its key in
/// `settings.thresholds`, a title, a help text, the slider range and how the value reads.
public struct ThresholdSetting: Identifiable, @unchecked Sendable {  // immutable; key paths are values
    /// How a value is shown and typed.
    public enum Unit: Sendable, Hashable {
        /// Seconds, shown in milliseconds.
        case seconds
        /// A fraction of the pad, shown as a percentage.
        case percent
        /// A plain ratio, shown as "2.0×".
        case ratio
        /// Degrees.
        case degrees
        /// Millimetres.
        case millimetres
        /// A plain number.
        case number
    }

    /// Where the setting is listed.
    public enum Group: String, Sendable, CaseIterable, Identifiable {
        /// How long things take.
        case timing = "Timing"
        /// How far fingers move.
        case movement = "Movement"
        /// Palms and resting fingers.
        case palms = "Palms"

        /// The group's ID.
        public var id: String { rawValue }
    }

    /// The key in `settings.thresholds`.
    public let id: String
    /// The title.
    public let title: String
    /// What it changes.
    public let help: String
    /// The value in ``Thresholds``.
    public let keyPath: WritableKeyPath<Thresholds, Double>
    /// The slider range.
    public let range: ClosedRange<Double>
    /// How the value reads.
    public let unit: Unit
    /// Where it is listed.
    public let group: Group

    /// The value as it is shown and typed: milliseconds, percent, or the value itself.
    public func displayValue(_ value: Double) -> Double {
        switch unit {
        case .seconds: (value * 1000).rounded()
        case .percent: (value * 1000).rounded() / 10
        default: (value * 100).rounded() / 100
        }
    }

    /// The stored value for a typed display value, clamped to the range and rounded to 3 decimals.
    public func value(fromDisplay display: Double) -> Double {
        let raw: Double =
            switch unit {
            case .seconds: display / 1000
            case .percent: display / 100
            default: display
            }
        return (min(max(raw, range.lowerBound), range.upperBound) * 1000).rounded() / 1000
    }

    /// The value as text: "120 ms", "12%", "2.0×", "20°", "30 mm".
    public func format(_ value: Double) -> String {
        switch unit {
        case .seconds: "\(Int((value * 1000).rounded())) ms"
        case .percent: value.formatted(.percent.precision(.fractionLength(0...1)))
        case .ratio: value.formatted(.number.precision(.fractionLength(1))) + "×"
        case .degrees: "\(Int(value.rounded()))°"
        case .millimetres: "\(Int(value.rounded())) mm"
        case .number: value.formatted(.number.precision(.fractionLength(1...2)))
        }
    }

    /// The unit's suffix in the value field.
    public var fieldSuffix: String {
        switch unit {
        case .seconds: "ms"
        case .percent: "%"
        case .ratio: "×"
        case .degrees: "°"
        case .millimetres: "mm"
        case .number: ""
        }
    }
}

/// The global settings the Settings screen offers (docs/07 §6).
public enum SettingsCatalog {
    /// Every numeric threshold of ``Thresholds`` (docs/04 §5.1), in the order the screen lists them.
    public static let thresholds: [ThresholdSetting] = [
        .init(
            id: "settleTime", title: "Settle time", help: "How long a finger count must hold before it counts.",
            keyPath: \.settleTime, range: 0.02...0.3, unit: .seconds, group: .timing),
        .init(
            id: "tapMaxDuration", title: "Longest tap", help: "Fingers that stay down longer are not a tap.",
            keyPath: \.tapMaxDuration, range: 0.05...0.6, unit: .seconds, group: .timing),
        .init(
            id: "doubleTapInterval", title: "Double-tap gap", help: "The longest pause between the two taps.",
            keyPath: \.doubleTapInterval, range: 0.1...0.8, unit: .seconds, group: .timing),
        .init(
            id: "longPressDuration", title: "Long-press time", help: "How long fingers must rest for a long-press.",
            keyPath: \.longPressDuration, range: 0.2...3, unit: .seconds, group: .timing),
        .init(
            id: "clickMaxDuration", title: "Longest click", help: "The longest the pad may stay pressed for a click.",
            keyPath: \.clickMaxDuration, range: 0.1...2, unit: .seconds, group: .timing),
        .init(
            id: "doubleClickInterval", title: "Double-click gap",
            help: "The longest pause between the release and the second press of a double-click.",
            keyPath: \.doubleClickInterval, range: 0.1...0.8, unit: .seconds, group: .timing),
        .init(
            id: "longClickDuration", title: "Long click time",
            help: "How long the pad must stay pressed for a long click.",
            keyPath: \.longClickDuration, range: 0.2...3, unit: .seconds, group: .timing),
        .init(
            id: "swipeMaxDuration", title: "Longest swipe", help: "A swipe must cover its distance within this time.",
            keyPath: \.swipeMaxDuration, range: 0.1...2, unit: .seconds, group: .timing),
        .init(
            id: "tapMaxMovement", title: "Tap movement",
            help: "How far fingers may move during a tap or long-press (of the pad's shorter side).",
            keyPath: \.tapMaxMovement, range: 0.005...0.1, unit: .percent, group: .movement),
        .init(
            id: "clickMaxMovement", title: "Click movement",
            help: "How far fingers may move while the pad is pressed (of the pad's shorter side).",
            keyPath: \.clickMaxMovement, range: 0.005...0.1, unit: .percent, group: .movement),
        .init(
            id: "swipeMinDistance", title: "Swipe distance", help: "How far a swipe must travel.",
            keyPath: \.swipeMinDistance, range: 0.03...0.5, unit: .percent, group: .movement),
        .init(
            id: "swipeDirectionRatio", title: "Swipe straightness",
            help: "How much the main direction must exceed the other for a 4-way swipe.",
            keyPath: \.swipeDirectionRatio, range: 1...5, unit: .ratio, group: .movement),
        .init(
            id: "slideActivation", title: "Slide start", help: "How far a slide moves before its first step.",
            keyPath: \.slideActivation, range: 0.005...0.1, unit: .percent, group: .movement),
        .init(
            id: "slideStep", title: "Slide step", help: "The distance per step of a slide (volume, brightness…).",
            keyPath: \.slideStep, range: 0.01...0.2, unit: .percent, group: .movement),
        .init(
            id: "pinchMinScale", title: "Pinch amount", help: "How much the spread of the fingers must change.",
            keyPath: \.pinchMinScale, range: 0.05...1, unit: .percent, group: .movement),
        .init(
            id: "rotateMinAngleDeg", title: "Rotation angle", help: "How far the fingers must turn.",
            keyPath: \.rotateMinAngleDeg, range: 5...90, unit: .degrees, group: .movement),
        .init(
            id: "edgeWidth", title: "Edge band", help: "How close to the edge an edge-swipe must start.",
            keyPath: \.edgeWidth, range: 0.01...0.2, unit: .percent, group: .movement),
        .init(
            id: "palmSizeThreshold", title: "Palm size", help: "Contacts larger than this are treated as palms.",
            keyPath: \.palmSizeThreshold, range: 0.5...5, unit: .number, group: .palms),
        .init(
            id: "palmAxisThreshold", title: "Palm length",
            help: "Contacts longer than this (millimetres) are treated as palms.",
            keyPath: \.palmAxisThreshold, range: 10...60, unit: .millimetres, group: .palms),
        .init(
            id: "edgeIgnoreMargin", title: "Ignore bottom edge",
            help: "Touches that start this close to the bottom of a built-in trackpad are ignored (0 is off).",
            keyPath: \.edgeIgnoreMargin, range: 0...0.05, unit: .percent, group: .palms),
    ]

    /// The threshold with key `id`.
    public static func threshold(_ id: String) -> ThresholdSetting? {
        thresholds.first { $0.id == id }
    }

    /// The choices for "ignore gestures after typing", in milliseconds (0 is off).
    public static let ignoreAfterTypingChoices = [0, 150, 250, 400, 600, 1000]
}
