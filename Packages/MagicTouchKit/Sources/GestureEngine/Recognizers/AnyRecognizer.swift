import ConfigModel
import Foundation

/// A recognizer of any kind, stored inline (no existential boxes on the per-frame path).
enum AnyRecognizer: Sendable {
    case tap(TapRecognizer)
    case doubleTap(DoubleTapRecognizer)
    case longPress(LongPressRecognizer)
    case swipe(SwipeRecognizer)
    case edgeSwipe(EdgeSwipeRecognizer)

    var state: RecognizerState {
        switch self {
        case .tap(let recognizer): recognizer.state
        case .doubleTap(let recognizer): recognizer.state
        case .longPress(let recognizer): recognizer.state
        case .swipe(let recognizer): recognizer.state
        case .edgeSwipe(let recognizer): recognizer.state
        }
    }

    var progress: Double {
        switch self {
        case .tap(let recognizer): recognizer.progress
        case .doubleTap(let recognizer): recognizer.progress
        case .longPress(let recognizer): recognizer.progress
        case .swipe(let recognizer): recognizer.progress
        case .edgeSwipe(let recognizer): recognizer.progress
        }
    }

    var claimsEarly: Bool {
        switch self {
        case .tap(let recognizer): recognizer.claimsEarly
        case .doubleTap(let recognizer): recognizer.claimsEarly
        case .longPress(let recognizer): recognizer.claimsEarly
        case .swipe(let recognizer): recognizer.claimsEarly
        case .edgeSwipe(let recognizer): recognizer.claimsEarly
        }
    }

    var toleratesLift: Bool {
        switch self {
        case .tap(let recognizer): recognizer.toleratesLift
        case .doubleTap(let recognizer): recognizer.toleratesLift
        case .longPress(let recognizer): recognizer.toleratesLift
        case .swipe(let recognizer): recognizer.toleratesLift
        case .edgeSwipe(let recognizer): recognizer.toleratesLift
        }
    }

    /// The first tap this double-tap recognizer may complete.
    var firstTap: PendingTap? {
        if case .doubleTap(let recognizer) = self { return recognizer.firstTap }
        return nil
    }

    /// The first tap this double-tap recognizer recorded at session end.
    var armedTap: PendingTap? {
        if case .doubleTap(let recognizer) = self { return recognizer.armedTap }
        return nil
    }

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
        }
    }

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
        }
    }

    /// Creates the recognizer for `rule` at the moment its candidacy starts.
    static func make(for rule: CompiledRule, session: Session, firstTap: PendingTap?) -> AnyRecognizer {
        let claimsEarly = rule.rule.trigger.claimEarly ?? false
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
        }
    }
}
