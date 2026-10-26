import ConfigModel
import Foundation
import TouchCore

/// One candidate rule in a session (docs/04 §4–6).
struct Candidate: Sendable {
    /// How the candidate ended up.
    enum Outcome: Sendable, Hashable {
        /// Still in play.
        case active
        /// It claimed the session.
        case won
        /// It failed or lost.
        case lost(FailReason)
    }

    let ruleIndex: Int
    let score: Int
    var recognizer: AnyRecognizer
    var outcome = Outcome.active
    /// Recognized, but a higher-scored candidate may still succeed (require-to-fail).
    var wantsWin = false
    /// How many events it produced.
    var fireCount = 0

    var isActive: Bool { outcome == .active }

    /// The per-device session state (snapshots for `mtctl` and tests).
    var displayState: RecognizerState {
        if case .lost(let reason) = outcome { return .failed(reason) }
        return recognizer.state
    }
}

/// A recognized tap that waits for a possible double-tap (docs/04 §6.3).
struct DeferredTap: Sendable {
    let event: GestureEvent
    /// The session whose armed double-taps block it.
    let blockingSession: UUID
}

/// The synchronous gesture engine. ``GestureEngine`` wraps it in an actor; tests and replay can
/// drive it directly. Deterministic: the same frames, ticks, rules and context always give the
/// same outputs.
struct EngineCore {
    /// A session ends if no frame arrives for this long (a missed empty frame).
    static let sessionTimeout = 0.250
    /// Claims clear this long after the session ends.
    static let claimClearDelay = 0.100
    /// Click-suppressing claims last long enough for the tap-to-click pair (docs/04 §7).
    static let clickClaimClearDelay = 0.150

    private(set) var ruleSet: CompiledRuleSet
    private(set) var context: EngineContext
    var activation: [ExclusionReason?] = []
    var tracker: SessionTracker
    var devices: [UInt64: DeviceState] = [:]
    var pendingTaps: [PendingTap] = []
    var deferred: [DeferredTap] = []
    var claim = ClaimState.none
    var claimClearAt: Double?
    var serial: UInt32 = 0
    /// The last key press from the keyboard tap (frame timebase), see ``noteKeyDown(_:)``.
    var typedAt: Double?
    /// Outputs produced since the last ``drainOutputs()``.
    var outputs: [EngineOutput] = []
    let claimCell: ClaimStateCell

    init(ruleSet: CompiledRuleSet = .empty, context: EngineContext = EngineContext(), claimCell: ClaimStateCell) {
        self.ruleSet = ruleSet
        self.context = context
        self.claimCell = claimCell
        tracker = SessionTracker(
            zones: ruleSet.zones, thresholds: ruleSet.thresholds, palmRejection: ruleSet.palmRejection)
        activation = Self.activation(of: ruleSet, in: context)
    }

    /// Whether timers are needed: a session, a pending double-tap, a deferred tap or a claim to
    /// clear. When false, the engine stops ticking.
    var needsTicks: Bool {
        !pendingTaps.isEmpty || !deferred.isEmpty || claimClearAt != nil
            || devices.values.contains { $0.session != nil }
    }

    /// Returns and clears the outputs produced so far.
    mutating func drainOutputs() -> [EngineOutput] {
        defer { outputs.removeAll(keepingCapacity: true) }
        return outputs
    }

    // MARK: - Inputs

    /// Replaces the rules. Sessions in progress are ignored from now until they end, because
    /// their candidates belong to the old rules.
    mutating func update(ruleSet: CompiledRuleSet) {
        self.ruleSet = ruleSet
        tracker = SessionTracker(
            zones: ruleSet.zones, thresholds: ruleSet.thresholds, palmRejection: ruleSet.palmRejection)
        activation = Self.activation(of: ruleSet, in: context)
        for id in Array(devices.keys) where devices[id]?.session != nil {
            devices[id]?.session?.ignored = true
            devices[id]?.candidates = []
            devices[id]?.excluded = []
        }
    }

    /// Replaces the context (frontmost app, switches, devices).
    mutating func update(context: EngineContext) {
        self.context = context
        activation = Self.activation(of: ruleSet, in: context)
    }

    /// Records a key press (frame timebase) for "ignore after typing" (docs/09 §5).
    mutating func noteKeyDown(_ time: Double) {
        if typedAt.map({ time > $0 }) ?? true { typedAt = time }
    }

    /// Drops every session, pending double-tap and deferred tap without firing anything, and
    /// clears the claim. Used when the system sleeps, the user switches away or the screen locks
    /// (docs/09 §6).
    mutating func reset() {
        devices.removeAll()
        pendingTaps.removeAll()
        deferred.removeAll()
        claimClearAt = nil
        if claim.claimed { setClaim(ClaimState(packed: UInt64(claim.sessionSerial) << 32)) }
    }

    /// Processes one frame.
    mutating func process(_ frame: TouchFrame) {
        let now = frame.timestamp
        advanceTimers(now: now)
        var device = devices[frame.deviceID] ?? DeviceState()
        let traits = context.traits(of: frame.deviceID)
        let (counted, lifted) = tracker.classify(frame, device: &device, traits: traits)
        if device.session == nil {
            guard !counted.isEmpty else {
                devices[frame.deviceID] = device
                return
            }
            beginSession(&device, deviceID: frame.deviceID, at: now, scale: traits.scale)
        }
        guard var session = device.session else { return }
        tracker.apply(counted: counted, lifted: lifted, at: now, to: &session)
        tracker.noteCount(of: &session)
        device.session = session
        if session.contactCount == 0 {
            endSession(&device, at: now, timedOut: false)
        } else {
            advance(&device, now: now)
            emitSnapshot(of: device)
        }
        devices[frame.deviceID] = device
        publishClickArmed()
    }

    /// Processes a physical press or release (docs/04 §14).
    mutating func process(_ button: ButtonEvent) {
        switch button.phase {
        case .down: press(at: button.timestamp)
        case .up: release(at: button.timestamp)
        }
        publishClickArmed()
    }

    /// Advances timers: settling, long-press, deferrals, claim clearing and session timeouts.
    mutating func tick(now: Double) {
        advanceTimers(now: now)
        for id in devices.keys.sorted() {
            guard var device = devices[id], device.session != nil else { continue }
            advance(&device, now: now)
            emitSnapshot(of: device)
            devices[id] = device
        }
        publishClickArmed()
    }

    // MARK: - Sessions

    private mutating func beginSession(
        _ device: inout DeviceState, deviceID: UInt64, at now: Double, scale: SIMD2<Float>
    ) {
        serial &+= 1
        var session = Session(id: UUID(), serial: serial, deviceID: deviceID, startTime: now, scale: scale)
        if ruleSet.ignoreAfterTyping > 0, let lastKey = [context.lastKeyDown, typedAt].compactMap(\.self).max(),
            now - lastKey >= 0, now - lastKey < ruleSet.ignoreAfterTyping
        {
            session.ignored = true
        }
        device.session = session
        device.candidates = []
        device.excluded = []
        device.tapSelectionCount = 0
        device.claimedEarly = false
        device.pressClaimed = false
        emit(.sessionBegan, session: session.id, device: deviceID, at: now)
    }

    /// Settles, selects candidates, updates recognizers and arbitrates.
    mutating func advance(_ device: inout DeviceState, now: Double) {
        guard var session = device.session else { return }
        if let previous = tracker.settleIfDue(&session, now: now) {
            device.session = session
            selectCandidates(&device, previousCount: previous)
        }
        if session.fingerCount > 0, session.maxFingerCount != device.tapSelectionCount {
            selectTapCandidates(&device)
        }
        updateRecognizers(&device, now: now)
        arbitrate(&device, now: now)
        // A candidate that claims early may become the top one later (a higher one failed).
        if device.session?.claimedBy == nil { claimEarlyIfNeeded(&device) }
    }

    /// Ends the device's session at `now` (the last frame's time).
    mutating func endSession(_ device: inout DeviceState, at now: Double, timedOut: Bool) {
        guard var session = device.session else { return }
        if session.fingerCount == 0, session.maxFingerCount > 0 {
            // A very fast tap: the settled count becomes the maximum count at lift.
            tracker.settle(&session, to: session.maxFingerCount, since: session.startTime)
            device.session = session
            selectCandidates(&device, previousCount: 0)
        }
        if session.maxFingerCount != device.tapSelectionCount { selectTapCandidates(&device) }
        if let last = device.session?.presses.indices.last, device.session?.presses[last].isHeld == true {
            // The fingers lifted: the press is over.
            device.session?.presses[last].upTime = now
        }
        endRecognizers(&device, now: now)
        arbitrate(&device, now: now)
        finishSession(&device, now: now)
        if claim.claimed, claim.sessionSerial == session.serial {
            claimClearAt = now + (claim.suppressClicks ? Self.clickClaimClearDelay : Self.claimClearDelay)
        }
        emit(
            .sessionEnded(fingers: session.fingerCount, duration: now - session.startTime, timedOut: timedOut),
            session: session.id, device: session.deviceID, at: now)
        device.session?.activeIDs = []
        emitSnapshot(of: device, active: false)
        device.session = nil
        device.candidates = []
    }

    private mutating func advanceTimers(now: Double) {
        for id in devices.keys.sorted() {
            guard var device = devices[id], let session = device.session,
                now - session.lastFrameTime > Self.sessionTimeout
            else { continue }
            endSession(&device, at: session.lastFrameTime, timedOut: true)
            device.excludedIDs = []
            devices[id] = device
        }
        let expired = pendingTaps.filter { now > $0.deadline + 1e-9 && devices[$0.deviceID]?.session == nil }
        if !expired.isEmpty {
            pendingTaps.removeAll { now > $0.deadline + 1e-9 && devices[$0.deviceID]?.session == nil }
            for sessionID in Set(expired.map(\.sessionID)) { releaseDeferred(blockedBy: sessionID, now: now) }
        }
        if let clearAt = claimClearAt, now >= clearAt - 1e-9 {
            claimClearAt = nil
            setClaim(ClaimState(packed: UInt64(claim.sessionSerial) << 32))
        }
    }

    // MARK: - Output helpers

    mutating func emit(_ kind: EngineDiagnostic.Kind, session: UUID?, device: UInt64, at time: Double) {
        outputs.append(.diagnostic(EngineDiagnostic(kind: kind, sessionID: session, deviceID: device, timestamp: time)))
    }

    mutating func setClaim(_ state: ClaimState) {
        claim = state
        claimCell.store(state)
    }
}
