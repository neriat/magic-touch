import ConfigModel
import Foundation

/// The checks shared by the click family (docs/04 §5.2, §14).
enum ClickChecks {
    /// The furthest the second click of a double-click may be from the first, in short-axis units.
    static let maxCentroidDistance: Float = 0.1

    /// Why a press does not count for a rule with `fingers`: the wrong finger count at the press,
    /// or movement while pressed (a click-drag).
    static func failure(of press: Press, fingers: Int, thresholds: Thresholds) -> FailReason? {
        if press.fingers != fingers { return .fingerCountChanged(from: fingers, to: press.fingers) }
        let moved = Double(press.movement)
        if moved > thresholds.clickMaxMovement {
            return .movedTooMuch(actual: moved, limit: thresholds.clickMaxMovement)
        }
        return nil
    }

    /// Fails a press held (or released) after `clickMaxDuration`.
    static func heldTooLong(_ press: Press, now: Double, thresholds: Thresholds) -> FailReason? {
        let held = (press.upTime ?? now) - press.downTime
        guard held > thresholds.clickMaxDuration + 1e-6 else { return nil }
        return .tooSlow(actual: held, limit: thresholds.clickMaxDuration)
    }
}

/// Click (docs/04 §5.2): the pad is pressed with the rule's fingers and released within
/// `clickMaxDuration`, moving at most `clickMaxMovement` while pressed. Recognized at the
/// release; every further valid press in the session fires again.
struct ClickRecognizer: Recognizer {
    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    private(set) var state: RecognizerState = .possible
    private(set) var fireCount = 0
    /// How many of the session's presses were judged.
    private var handled = 0
    private var pressing = false

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: pressing ? 0.5 : 0
        default: 0
        }
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }
    /// No press yet: it does not hold back other candidates (docs/04 §14).
    var awaitsPress: Bool { state == .possible && handled == 0 && !pressing }
    /// Whether a new press could still fire it.
    var acceptsPress: Bool { state == .possible || state == .recognized }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        judge(session, now: now)
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        if let signal = judge(session, now: now) { return signal }
        guard state == .possible, session.presses.isEmpty else { return nil }
        state = .failed(.notClicked)
        return .failed(.notClicked)
    }

    private mutating func judge(_ session: Session, now: Double) -> RecognizerSignal? {
        guard acceptsPress else { return nil }
        pressing = false
        while handled < session.presses.count {
            let press = session.presses[handled]
            if let failure = ClickChecks.failure(of: press, fingers: fingers, thresholds: thresholds)
                ?? ClickChecks.heldTooLong(press, now: now, thresholds: thresholds)
            {
                handled += 1
                if let signal = reject(failure) { return signal }
                continue
            }
            guard press.upTime != nil else {
                pressing = true
                return nil
            }
            handled += 1
            state = .recognized
            fireCount += 1
            return .recognized
        }
        return nil
    }

    /// Fails a possible recognizer; after it fired, a bad press is only skipped.
    private mutating func reject(_ reason: FailReason) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        state = .failed(reason)
        return .failed(reason)
    }
}

/// Double-click (docs/04 §5.2): two clicks with the same fingers, the second press within
/// `doubleClickInterval` of the first release and within 0.1 of the first click's centroid.
///
/// The two clicks may happen in one session (the fingers stay down) or in two. Across sessions
/// it exposes ``armedTap`` at session end, like ``DoubleTapRecognizer``, and the engine hands the
/// record to the next session's recognizer as ``firstTap``.
struct DoubleClickRecognizer: Recognizer {
    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    /// The first click from an earlier session, when this session may hold the second.
    let firstTap: PendingTap?
    private(set) var state: RecognizerState = .possible
    /// Set at session end when the session's last click may be the first of a pair.
    private(set) var armedTap: PendingTap?
    /// The first click in this session: when it was released and where.
    private var first: (release: Double, centroid: SIMD2<Float>)?
    private var handled = 0
    private var pressing = false

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds, firstTap: PendingTap?) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
        self.firstTap = firstTap
        if let firstTap { first = (firstTap.endTime, firstTap.centroid) }
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible: first != nil || pressing ? 0.5 : 0
        default: 0
        }
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }
    var awaitsPress: Bool { state == .possible && handled == 0 && !pressing }
    var acceptsPress: Bool { state == .possible }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        if let signal = judge(session, now: now) { return signal }
        // No second press in time.
        guard state == .possible, !pressing, let first, now > first.release + thresholds.doubleClickInterval + 1e-6
        else { return nil }
        return fail(.tooSlow(actual: now - first.release, limit: thresholds.doubleClickInterval))
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        if let signal = judge(session, now: now) { return signal }
        guard state == .possible else { return nil }
        guard handled > 0, let first else { return fail(.notClicked) }
        // A valid first click: wait for the second one in the next session.
        armedTap = PendingTap(
            ruleID: ruleID, deviceID: session.deviceID, sessionID: session.id, centroid: first.centroid,
            endTime: first.release, interval: thresholds.doubleClickInterval)
        return nil
    }

    private mutating func judge(_ session: Session, now: Double) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        pressing = false
        while handled < session.presses.count {
            let press = session.presses[handled]
            if let failure = ClickChecks.failure(of: press, fingers: fingers, thresholds: thresholds)
                ?? ClickChecks.heldTooLong(press, now: now, thresholds: thresholds)
            {
                handled += 1
                return fail(failure)
            }
            if let first {
                if press.downTime > first.release + thresholds.doubleClickInterval + 1e-6 {
                    handled += 1
                    return fail(
                        .tooSlow(actual: press.downTime - first.release, limit: thresholds.doubleClickInterval))
                }
                let distance = length(press.centroid - first.centroid)
                if distance > ClickChecks.maxCentroidDistance {
                    handled += 1
                    return fail(
                        .movedTooMuch(actual: Double(distance), limit: Double(ClickChecks.maxCentroidDistance)))
                }
            }
            guard let release = press.upTime else {
                pressing = true
                return nil
            }
            handled += 1
            if first != nil {
                state = .recognized
                return .recognized
            }
            first = (release, press.centroid)
        }
        return nil
    }

    private mutating func fail(_ reason: FailReason) -> RecognizerSignal? {
        state = .failed(reason)
        return .failed(reason)
    }
}

/// Long click (docs/04 §5.2): the pad stays pressed for `longClickDuration` with the rule's
/// fingers, moving at most `clickMaxMovement`. Fires while held; with a repeat interval it keeps
/// firing until the release. Every further press in the session can fire it again.
struct LongClickRecognizer: Recognizer {
    let ruleID: UUID
    let fingers: Int
    let thresholds: Thresholds
    let repeatInterval: Double?
    private(set) var state: RecognizerState = .possible
    private(set) var fireCount = 0
    private var handled = 0
    /// The press that fired, and when it repeats next.
    private var firedPress: Int?
    private var nextRepeat: Double?
    private var heldSince: Double?
    private var lastNow: Double = 0

    init(ruleID: UUID, fingers: Int, thresholds: Thresholds, repeatInterval: Double?) {
        self.ruleID = ruleID
        self.fingers = fingers
        self.thresholds = thresholds
        self.repeatInterval = repeatInterval.flatMap { $0 > 0 ? $0 : nil }
    }

    var progress: Double {
        switch state {
        case .recognized: 1
        case .possible:
            heldSince.map { min(1, max(0, (lastNow - $0) / thresholds.longClickDuration)) } ?? 0
        default: 0
        }
    }

    var claimsEarly: Bool { false }
    var toleratesLift: Bool { true }
    var awaitsPress: Bool { state == .possible && handled == 0 && heldSince == nil }
    var acceptsPress: Bool { state == .possible || state == .recognized }

    mutating func update(_ session: Session, now: Double) -> RecognizerSignal? {
        lastNow = now
        return judge(session, now: now)
    }

    mutating func sessionEnded(_ session: Session, now: Double) -> RecognizerSignal? {
        lastNow = now
        if let signal = judge(session, now: now) { return signal }
        guard state == .possible, session.presses.isEmpty else { return nil }
        state = .failed(.notClicked)
        return .failed(.notClicked)
    }

    private mutating func judge(_ session: Session, now: Double) -> RecognizerSignal? {
        guard acceptsPress else { return nil }
        heldSince = nil
        while handled < session.presses.count {
            let index = handled
            let press = session.presses[index]
            if firedPress == index {
                guard press.isHeld else {
                    handled += 1
                    firedPress = nil
                    nextRepeat = nil
                    continue
                }
                return repeatIfDue(press, now: now)
            }
            if let failure = ClickChecks.failure(of: press, fingers: fingers, thresholds: thresholds) {
                handled += 1
                if let signal = reject(failure) { return signal }
                continue
            }
            let held = (press.upTime ?? now) - press.downTime
            if held >= thresholds.longClickDuration - 1e-6 {
                firedPress = index
                nextRepeat = repeatInterval.map { press.downTime + thresholds.longClickDuration + $0 }
                state = .recognized
                fireCount += 1
                if !press.isHeld {
                    handled += 1
                    firedPress = nil
                }
                return .recognized
            }
            guard !press.isHeld else {
                heldSince = press.downTime
                return nil
            }
            handled += 1
            if let signal = reject(.tooShort(actual: held, needed: thresholds.longClickDuration, unit: .seconds)) {
                return signal
            }
        }
        return nil
    }

    /// It fired for this press: repeats while held and still.
    private mutating func repeatIfDue(_ press: Press, now: Double) -> RecognizerSignal? {
        guard let interval = repeatInterval, let due = nextRepeat, now >= due - 1e-6,
            Double(press.movement) <= thresholds.clickMaxMovement
        else { return nil }
        nextRepeat = due + interval
        fireCount += 1
        return .recognized
    }

    private mutating func reject(_ reason: FailReason) -> RecognizerSignal? {
        guard state == .possible else { return nil }
        state = .failed(reason)
        return .failed(reason)
    }
}
