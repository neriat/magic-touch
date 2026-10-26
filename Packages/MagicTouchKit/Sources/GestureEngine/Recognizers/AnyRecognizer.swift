import ConfigModel
import Foundation

/// A recognizer of any kind, stored inline (no existential boxes on the per-frame path).
enum AnyRecognizer: Sendable {
    case tap(TapRecognizer)
    case doubleTap(DoubleTapRecognizer)
    case longPress(LongPressRecognizer)
    case swipe(SwipeRecognizer)
    case edgeSwipe(EdgeSwipeRecognizer)
    case slide(SlideRecognizer)
    case pinch(PinchRecognizer)
    case rotate(RotateRecognizer)
    case tipTap(TipTapRecognizer)
    case click(ClickRecognizer)
    case doubleClick(DoubleClickRecognizer)
    case longClick(LongClickRecognizer)

    var state: RecognizerState {
        switch self {
        case .tap(let recognizer): recognizer.state
        case .doubleTap(let recognizer): recognizer.state
        case .longPress(let recognizer): recognizer.state
        case .swipe(let recognizer): recognizer.state
        case .edgeSwipe(let recognizer): recognizer.state
        case .slide(let recognizer): recognizer.state
        case .pinch(let recognizer): recognizer.state
        case .rotate(let recognizer): recognizer.state
        case .tipTap(let recognizer): recognizer.state
        case .click(let recognizer): recognizer.state
        case .doubleClick(let recognizer): recognizer.state
        case .longClick(let recognizer): recognizer.state
        }
    }

    var progress: Double {
        switch self {
        case .tap(let recognizer): recognizer.progress
        case .doubleTap(let recognizer): recognizer.progress
        case .longPress(let recognizer): recognizer.progress
        case .swipe(let recognizer): recognizer.progress
        case .edgeSwipe(let recognizer): recognizer.progress
        case .slide(let recognizer): recognizer.progress
        case .pinch(let recognizer): recognizer.progress
        case .rotate(let recognizer): recognizer.progress
        case .tipTap(let recognizer): recognizer.progress
        case .click(let recognizer): recognizer.progress
        case .doubleClick(let recognizer): recognizer.progress
        case .longClick(let recognizer): recognizer.progress
        }
    }

    var claimsEarly: Bool {
        switch self {
        case .tap(let recognizer): recognizer.claimsEarly
        case .doubleTap(let recognizer): recognizer.claimsEarly
        case .longPress(let recognizer): recognizer.claimsEarly
        case .swipe(let recognizer): recognizer.claimsEarly
        case .edgeSwipe(let recognizer): recognizer.claimsEarly
        case .slide(let recognizer): recognizer.claimsEarly
        case .pinch(let recognizer): recognizer.claimsEarly
        case .rotate(let recognizer): recognizer.claimsEarly
        case .tipTap(let recognizer): recognizer.claimsEarly
        case .click(let recognizer): recognizer.claimsEarly
        case .doubleClick(let recognizer): recognizer.claimsEarly
        case .longClick(let recognizer): recognizer.claimsEarly
        }
    }

    var toleratesLift: Bool {
        switch self {
        case .tap(let recognizer): recognizer.toleratesLift
        case .doubleTap(let recognizer): recognizer.toleratesLift
        case .longPress(let recognizer): recognizer.toleratesLift
        case .swipe(let recognizer): recognizer.toleratesLift
        case .edgeSwipe(let recognizer): recognizer.toleratesLift
        case .slide(let recognizer): recognizer.toleratesLift
        case .pinch(let recognizer): recognizer.toleratesLift
        case .rotate(let recognizer): recognizer.toleratesLift
        case .tipTap(let recognizer): recognizer.toleratesLift
        case .click(let recognizer): recognizer.toleratesLift
        case .doubleClick(let recognizer): recognizer.toleratesLift
        case .longClick(let recognizer): recognizer.toleratesLift
        }
    }

    /// The first tap (or click) this double-tap (or double-click) recognizer may complete.
    var firstTap: PendingTap? {
        switch self {
        case .doubleTap(let recognizer): recognizer.firstTap
        case .doubleClick(let recognizer): recognizer.firstTap
        default: nil
        }
    }

    /// The first tap (or click) this double-tap (or double-click) recognizer recorded at
    /// session end.
    var armedTap: PendingTap? {
        switch self {
        case .doubleTap(let recognizer): recognizer.armedTap
        case .doubleClick(let recognizer): recognizer.armedTap
        default: nil
        }
    }

    /// A click-family recognizer that has seen no press yet. It does not hold back lower
    /// candidates (docs/04 §14).
    var awaitsPress: Bool {
        switch self {
        case .click(let recognizer): recognizer.awaitsPress
        case .doubleClick(let recognizer): recognizer.awaitsPress
        case .longClick(let recognizer): recognizer.awaitsPress
        default: false
        }
    }

    /// Whether a new physical press could still make it fire (click family only).
    var acceptsPress: Bool {
        switch self {
        case .click(let recognizer): recognizer.acceptsPress
        case .doubleClick(let recognizer): recognizer.acceptsPress
        case .longClick(let recognizer): recognizer.acceptsPress
        default: false
        }
    }

    // swiftlint:disable cyclomatic_complexity
    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        switch self {
        case .tap(var recognizer):
            defer { self = .tap(recognizer) }
            return recognizer.update(session, now: now)
        case .doubleTap(var recognizer):
            defer { self = .doubleTap(recognizer) }
            return recognizer.update(session, now: now)
        case .longPress(var recognizer):
            defer { self = .longPress(recognizer) }
            return recognizer.update(session, now: now)
        case .swipe(var recognizer):
            defer { self = .swipe(recognizer) }
            return recognizer.update(session, now: now)
        case .edgeSwipe(var recognizer):
            defer { self = .edgeSwipe(recognizer) }
            return recognizer.update(session, now: now)
        case .slide(var recognizer):
            defer { self = .slide(recognizer) }
            return recognizer.update(session, now: now)
        case .pinch(var recognizer):
            defer { self = .pinch(recognizer) }
            return recognizer.update(session, now: now)
        case .rotate(var recognizer):
            defer { self = .rotate(recognizer) }
            return recognizer.update(session, now: now)
        case .tipTap(var recognizer):
            defer { self = .tipTap(recognizer) }
            return recognizer.update(session, now: now)
        case .click(var recognizer):
            defer { self = .click(recognizer) }
            return recognizer.update(session, now: now)
        case .doubleClick(var recognizer):
            defer { self = .doubleClick(recognizer) }
            return recognizer.update(session, now: now)
        case .longClick(var recognizer):
            defer { self = .longClick(recognizer) }
            return recognizer.update(session, now: now)
        }
    }
    // swiftlint:enable cyclomatic_complexity

    // swiftlint:disable cyclomatic_complexity
    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        switch self {
        case .tap(var recognizer):
            defer { self = .tap(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .doubleTap(var recognizer):
            defer { self = .doubleTap(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .longPress(var recognizer):
            defer { self = .longPress(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .swipe(var recognizer):
            defer { self = .swipe(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .edgeSwipe(var recognizer):
            defer { self = .edgeSwipe(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .slide(var recognizer):
            defer { self = .slide(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .pinch(var recognizer):
            defer { self = .pinch(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .rotate(var recognizer):
            defer { self = .rotate(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .tipTap(var recognizer):
            defer { self = .tipTap(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .click(var recognizer):
            defer { self = .click(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .doubleClick(var recognizer):
            defer { self = .doubleClick(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        case .longClick(var recognizer):
            defer { self = .longClick(recognizer) }
            return recognizer.sessionEnded(session, now: now)
        }
    }
    // swiftlint:enable cyclomatic_complexity

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Creates the recognizer for `rule` at the moment its candidacy starts.
    static func make(for rule: CompiledRule, session: Session, firstTap: PendingTap?) -> AnyRecognizer {
        let claimsEarly = rule.rule.trigger.claimEarly ?? false
        // Slides, pinches and rotates in a zone claim as soon as they are the top candidate
        // after settling (docs/04 §7), so system scrolling never starts there.
        let claimsEarlyInZone = rule.rule.trigger.claimEarly ?? (rule.zone != nil)
        switch rule.kind {
        case .tap:
            return .tap(TapRecognizer(ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds))
        case .doubleTap:
            return .doubleTap(
                DoubleTapRecognizer(
                    ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds, firstTap: firstTap))
        case .longPress(let repeatInterval):
            return .longPress(
                LongPressRecognizer(
                    ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds,
                    repeatInterval: repeatInterval, startTime: session.settledSince))
        case .swipe(let direction):
            return .swipe(
                SwipeRecognizer(
                    ruleID: rule.id, direction: direction, thresholds: rule.thresholds,
                    startTime: session.settledSince, startTranslation: session.translationBase,
                    claimsEarly: claimsEarly))
        case .edgeSwipe(let edge, let direction):
            return .edgeSwipe(
                EdgeSwipeRecognizer(
                    ruleID: rule.id, edge: edge, direction: direction, thresholds: rule.thresholds,
                    startTime: session.settledSince, startTranslation: session.translationBase,
                    claimsEarly: claimsEarly))
        case .slide(let axis, let invert):
            return .slide(
                SlideRecognizer(
                    ruleID: rule.id, axis: axis, invert: invert, thresholds: rule.thresholds,
                    startTranslation: session.translationBase, claimsEarly: claimsEarlyInZone))
        case .pinch(let direction, let continuous):
            return .pinch(
                PinchRecognizer(
                    ruleID: rule.id, direction: direction, continuous: continuous, thresholds: rule.thresholds,
                    startScale: session.scaleBase, startRotation: session.rotationBase,
                    startTranslation: session.translationBase,
                    claimsEarly: claimsEarlyInZone))
        case .rotate(let direction, let continuous):
            return .rotate(
                RotateRecognizer(
                    ruleID: rule.id, direction: direction, continuous: continuous, thresholds: rule.thresholds,
                    startRotation: session.rotationBase, startScale: session.scaleBase,
                    startTranslation: session.translationBase,
                    claimsEarly: claimsEarlyInZone))
        case .tipTap(let side):
            return .tipTap(TipTapRecognizer(ruleID: rule.id, side: side, thresholds: rule.thresholds, session: session))
        case .click:
            return .click(ClickRecognizer(ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds))
        case .doubleClick:
            return .doubleClick(
                DoubleClickRecognizer(
                    ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds, firstTap: firstTap))
        case .longClick(let repeatInterval):
            return .longClick(
                LongClickRecognizer(
                    ruleID: rule.id, fingers: rule.fingers, thresholds: rule.thresholds,
                    repeatInterval: repeatInterval))
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length
}
