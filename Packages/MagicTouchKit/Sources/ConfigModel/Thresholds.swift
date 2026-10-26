/// When a swipe fires (docs/04 §5.2).
public enum SwipeFireMode: String, Codable, Sendable, Hashable, CaseIterable {
    /// As soon as the distance threshold is crossed.
    case onThreshold
    /// When the fingers lift, if the swipe is still valid. Lets the user cancel by moving back.
    case onLift
}

/// Recognition thresholds (docs/04 §5.1).
///
/// Distances are in normalized units of the pad's shorter axis (docs/03 §4). Times are in
/// seconds. Every value can be set globally and overridden per rule with ``ThresholdOverrides``.
/// Missing keys decode to their defaults, so older and hand-written files load.
public struct Thresholds: Codable, Sendable, Hashable {
    /// How long a finger count must hold before it counts.
    public var settleTime: Double = 0.060
    /// The longest a tap may last.
    public var tapMaxDuration: Double = 0.200
    /// The most a tap (or long-press) contact may move.
    public var tapMaxMovement: Double = 0.030
    /// The longest gap between the two taps of a double-tap.
    public var doubleTapInterval: Double = 0.300
    /// How long fingers must stay down for a long-press.
    public var longPressDuration: Double = 0.500
    /// The longest a click may stay pressed (press to release).
    public var clickMaxDuration: Double = 0.500
    /// The most a contact may move while the pad is pressed (click, double-click, long click).
    public var clickMaxMovement: Double = 0.030
    /// The longest gap between the first release and the second press of a double-click.
    public var doubleClickInterval: Double = 0.350
    /// How long the pad must stay pressed for a long click.
    public var longClickDuration: Double = 0.500
    /// How far a swipe must travel.
    public var swipeMinDistance: Double = 0.120
    /// The longest a swipe may take to reach ``swipeMinDistance``.
    public var swipeMaxDuration: Double = 0.800
    /// How much the dominant axis must exceed the other for a 4-way swipe.
    public var swipeDirectionRatio: Double = 2.0
    /// When a swipe fires.
    public var swipeFireMode: SwipeFireMode = .onThreshold
    /// How far a slide must move before it begins.
    public var slideActivation: Double = 0.020
    /// The slide distance per step.
    public var slideStep: Double = 0.040
    /// Whether the slide step shrinks as velocity rises.
    public var slideAcceleration = false
    /// The spread change a pinch needs (0.25 = 25%).
    public var pinchMinScale: Double = 0.25
    /// The rotation a rotate gesture needs, in degrees.
    public var rotateMinAngleDeg: Double = 20
    /// The width of the edge band an edge-swipe must start in.
    public var edgeWidth: Double = 0.050
    /// Contacts larger than this are palms.
    public var palmSizeThreshold: Double = 1.6
    /// Contacts whose major axis (millimetres) is larger than this are palms.
    public var palmAxisThreshold: Double = 30
    /// Contacts that start this close to the bottom edge of a built-in pad are ignored (0…0.05).
    public var edgeIgnoreMargin: Double = 0

    /// Creates thresholds with the default values.
    public init() {}

    /// The default thresholds (docs/04 §5.1).
    public static let defaults = Thresholds()

    private enum CodingKeys: String, CodingKey {
        case settleTime, tapMaxDuration, tapMaxMovement, doubleTapInterval, longPressDuration
        case clickMaxDuration, clickMaxMovement, doubleClickInterval, longClickDuration
        case swipeMinDistance, swipeMaxDuration, swipeDirectionRatio, swipeFireMode
        case slideActivation, slideStep, slideAcceleration, pinchMinScale, rotateMinAngleDeg
        case edgeWidth, palmSizeThreshold, palmAxisThreshold, edgeIgnoreMargin
    }

    /// Decodes thresholds. Missing keys keep their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let decoded = try container.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        try read(.settleTime, &settleTime)
        try read(.tapMaxDuration, &tapMaxDuration)
        try read(.tapMaxMovement, &tapMaxMovement)
        try read(.doubleTapInterval, &doubleTapInterval)
        try read(.longPressDuration, &longPressDuration)
        try read(.clickMaxDuration, &clickMaxDuration)
        try read(.clickMaxMovement, &clickMaxMovement)
        try read(.doubleClickInterval, &doubleClickInterval)
        try read(.longClickDuration, &longClickDuration)
        try read(.swipeMinDistance, &swipeMinDistance)
        try read(.swipeMaxDuration, &swipeMaxDuration)
        try read(.swipeDirectionRatio, &swipeDirectionRatio)
        try read(.swipeFireMode, &swipeFireMode)
        try read(.slideActivation, &slideActivation)
        try read(.slideStep, &slideStep)
        try read(.slideAcceleration, &slideAcceleration)
        try read(.pinchMinScale, &pinchMinScale)
        try read(.rotateMinAngleDeg, &rotateMinAngleDeg)
        try read(.edgeWidth, &edgeWidth)
        try read(.palmSizeThreshold, &palmSizeThreshold)
        try read(.palmAxisThreshold, &palmAxisThreshold)
        try read(.edgeIgnoreMargin, &edgeIgnoreMargin)
    }
}

/// Per-rule threshold overrides. `nil` fields fall back to the global ``Thresholds``.
public struct ThresholdOverrides: Codable, Sendable, Hashable {
    /// Overrides ``Thresholds/settleTime``.
    public var settleTime: Double?
    /// Overrides ``Thresholds/tapMaxDuration``.
    public var tapMaxDuration: Double?
    /// Overrides ``Thresholds/tapMaxMovement``.
    public var tapMaxMovement: Double?
    /// Overrides ``Thresholds/doubleTapInterval``.
    public var doubleTapInterval: Double?
    /// Overrides ``Thresholds/longPressDuration``.
    public var longPressDuration: Double?
    /// Overrides ``Thresholds/clickMaxDuration``.
    public var clickMaxDuration: Double?
    /// Overrides ``Thresholds/clickMaxMovement``.
    public var clickMaxMovement: Double?
    /// Overrides ``Thresholds/doubleClickInterval``.
    public var doubleClickInterval: Double?
    /// Overrides ``Thresholds/longClickDuration``.
    public var longClickDuration: Double?
    /// Overrides ``Thresholds/swipeMinDistance``.
    public var swipeMinDistance: Double?
    /// Overrides ``Thresholds/swipeMaxDuration``.
    public var swipeMaxDuration: Double?
    /// Overrides ``Thresholds/swipeDirectionRatio``.
    public var swipeDirectionRatio: Double?
    /// Overrides ``Thresholds/swipeFireMode``.
    public var swipeFireMode: SwipeFireMode?
    /// Overrides ``Thresholds/slideActivation``.
    public var slideActivation: Double?
    /// Overrides ``Thresholds/slideStep``.
    public var slideStep: Double?
    /// Overrides ``Thresholds/slideAcceleration``.
    public var slideAcceleration: Bool?
    /// Overrides ``Thresholds/pinchMinScale``.
    public var pinchMinScale: Double?
    /// Overrides ``Thresholds/rotateMinAngleDeg``.
    public var rotateMinAngleDeg: Double?
    /// Overrides ``Thresholds/edgeWidth``.
    public var edgeWidth: Double?

    /// Creates empty overrides.
    public init() {}

    /// `base` with every non-nil override applied.
    public func applied(to base: Thresholds) -> Thresholds {  // swiftlint:disable:this cyclomatic_complexity
        var result = base
        if let settleTime { result.settleTime = settleTime }
        if let tapMaxDuration { result.tapMaxDuration = tapMaxDuration }
        if let tapMaxMovement { result.tapMaxMovement = tapMaxMovement }
        if let doubleTapInterval { result.doubleTapInterval = doubleTapInterval }
        if let longPressDuration { result.longPressDuration = longPressDuration }
        if let clickMaxDuration { result.clickMaxDuration = clickMaxDuration }
        if let clickMaxMovement { result.clickMaxMovement = clickMaxMovement }
        if let doubleClickInterval { result.doubleClickInterval = doubleClickInterval }
        if let longClickDuration { result.longClickDuration = longClickDuration }
        if let swipeMinDistance { result.swipeMinDistance = swipeMinDistance }
        if let swipeMaxDuration { result.swipeMaxDuration = swipeMaxDuration }
        if let swipeDirectionRatio { result.swipeDirectionRatio = swipeDirectionRatio }
        if let swipeFireMode { result.swipeFireMode = swipeFireMode }
        if let slideActivation { result.slideActivation = slideActivation }
        if let slideStep { result.slideStep = slideStep }
        if let slideAcceleration { result.slideAcceleration = slideAcceleration }
        if let pinchMinScale { result.pinchMinScale = pinchMinScale }
        if let rotateMinAngleDeg { result.rotateMinAngleDeg = rotateMinAngleDeg }
        if let edgeWidth { result.edgeWidth = edgeWidth }
        return result
    }
}
