import ConfigModel
import Foundation

/// Arbitration (docs/04 §6) and claims (docs/04 §7).
extension EngineCore {
    /// Updates every active candidate, or only the claimant once the session is claimed.
    mutating func updateRecognizers(_ device: inout DeviceState, now: Double) {
        guard let session = device.session else { return }
        for index in device.candidates.indices {
            let candidate = device.candidates[index]
            switch candidate.outcome {
            case .won:
                if leftStayZone(candidate, session: session) && candidate.recognizer.toleratesLift
                    && ruleSet.rules[candidate.ruleIndex].kind.isContinuous
                {
                    // A continuous claimant in a `.stay` zone ends when the fingers leave it.
                    fire(&device, candidate: index, kind: .continuousEnded, now: now)
                    device.candidates[index].outcome = .lost(.leftZone)
                    let rule = ruleSet.rules[candidate.ruleIndex]
                    emit(
                        .candidateFailed(ruleID: rule.id, ruleName: rule.name, reason: .leftZone),
                        session: session.id, device: session.deviceID, at: now)
                } else if let signal = device.candidates[index].recognizer.update(session, now: now) {
                    handleClaimant(&device, candidate: index, signal: signal, now: now)
                }
            case .active where session.claimedBy == nil:
                if leftStayZone(candidate, session: session) {
                    fail(&device, candidate: index, .leftZone, at: now)
                } else if candidate.wantsWin && ruleSet.rules[candidate.ruleIndex].kind.isContinuous {
                    // A continuous gesture that began waits for higher candidates without
                    // stepping; its movement turns into steps once it wins.
                    continue
                } else if let signal = device.candidates[index].recognizer.update(session, now: now) {
                    handle(&device, candidate: index, signal: signal, now: now)
                }
            default:
                continue
            }
        }
    }

    /// Tells every recognizer that the session ended.
    mutating func endRecognizers(_ device: inout DeviceState, now: Double) {
        guard let session = device.session else { return }
        for index in device.candidates.indices {
            switch device.candidates[index].outcome {
            case .won:
                if let signal = device.candidates[index].recognizer.sessionEnded(session, now: now) {
                    handleClaimant(&device, candidate: index, signal: signal, now: now)
                }
            case .active:
                if let signal = device.candidates[index].recognizer.sessionEnded(session, now: now) {
                    handle(&device, candidate: index, signal: signal, now: now)
                }
            case .lost:
                continue
            }
        }
    }

    private mutating func handle(
        _ device: inout DeviceState, candidate index: Int, signal: RecognizerSignal, now: Double
    ) {
        switch signal {
        case .failed(let reason): fail(&device, candidate: index, reason, at: now)
        case .recognized, .began: device.candidates[index].wantsWin = true
        case .step, .ended: break  // continuous recognizers step only after winning
        }
    }

    private mutating func handleClaimant(
        _ device: inout DeviceState, candidate index: Int, signal: RecognizerSignal, now: Double
    ) {
        switch signal {
        case .recognized: fire(&device, candidate: index, kind: .discrete, now: now)
        case .began: fire(&device, candidate: index, kind: .continuousBegan, now: now)
        case .step(let step): fire(&device, candidate: index, kind: .continuousStep(step), now: now)
        case .ended: fire(&device, candidate: index, kind: .continuousEnded, now: now)
        case .failed: break
        }
    }

    /// Marks a candidate failed and reports it.
    mutating func fail(_ device: inout DeviceState, candidate index: Int, _ reason: FailReason, at now: Double) {
        guard device.candidates[index].isActive, let session = device.session else { return }
        device.candidates[index].outcome = .lost(reason)
        device.candidates[index].wantsWin = false
        let rule = ruleSet.rules[device.candidates[index].ruleIndex]
        emit(
            .candidateFailed(ruleID: rule.id, ruleName: rule.name, reason: reason), session: session.id,
            device: session.deviceID, at: now)
        // A double-tap that cannot complete its pair releases the first tap.
        if let firstTap = device.candidates[index].recognizer.firstTap {
            pendingTaps.removeAll { $0.ruleID == firstTap.ruleID && $0.sessionID == firstTap.sessionID }
            releaseDeferred(blockedBy: firstTap.sessionID, now: now)
        }
    }

    /// Require-to-fail (docs/04 §6.2): the highest-scored active candidate decides. If it
    /// recognized, it wins; if it is still possible, everything below waits.
    mutating func arbitrate(_ device: inout DeviceState, now: Double) {
        // A click candidate with no press yet does not hold back the others (docs/04 §14).
        guard device.session?.claimedBy == nil,
            let top = device.candidates.firstIndex(where: { $0.isActive && !$0.recognizer.awaitsPress }),
            device.candidates[top].wantsWin
        else { return }
        award(&device, candidate: top, now: now)
    }

    private mutating func award(_ device: inout DeviceState, candidate index: Int, now: Double) {
        guard var session = device.session else { return }
        let rule = ruleSet.rules[device.candidates[index].ruleIndex]
        session.claimedBy = rule.id
        device.session = session
        device.candidates[index].outcome = .won
        device.candidates[index].wantsWin = false
        for other in device.candidates.indices where device.candidates[other].isActive {
            fail(&device, candidate: other, .lostToHigherPriority(rule.id), at: now)
        }
        claim(for: rule, session: session, early: false, now: now)
        if let firstTap = device.candidates[index].recognizer.firstTap {
            // The double-tap completed: the first tap's deferred single tap is dropped.
            pendingTaps.removeAll { $0.sessionID == firstTap.sessionID }
            cancelDeferred(blockedBy: firstTap.sessionID, now: now)
        }
        switch device.candidates[index].recognizer.state {
        case .began, .changed: fire(&device, candidate: index, kind: .continuousBegan, now: now)
        case .ended:
            // It began, but only won when the session ended (a higher candidate was pending).
            fire(&device, candidate: index, kind: .continuousBegan, now: now)
            fire(&device, candidate: index, kind: .continuousEnded, now: now)
        default: fire(&device, candidate: index, kind: .discrete, now: now)
        }
    }

    /// At session end, with no winner: a recognized tap that waits for an armed double-tap is
    /// deferred (docs/04 §6.3), and armed double-taps are kept for the next session.
    mutating func finishSession(_ device: inout DeviceState, now: Double) {
        guard let session = device.session else { return }
        let armed = device.candidates.filter(\.isActive).compactMap(\.recognizer.armedTap)
        for tap in armed {
            let replaced = pendingTaps.filter { $0.ruleID == tap.ruleID && $0.deviceID == tap.deviceID }
            pendingTaps.removeAll { $0.ruleID == tap.ruleID && $0.deviceID == tap.deviceID }
            pendingTaps.append(tap)
            for old in replaced { releaseDeferred(blockedBy: old.sessionID, now: now) }
        }
        guard session.claimedBy == nil,
            let waiting = device.candidates.firstIndex(where: {
                $0.isActive && $0.wantsWin && !ruleSet.rules[$0.ruleIndex].kind.isContinuous
            })
        else { return }
        let rule = ruleSet.rules[device.candidates[waiting].ruleIndex]
        for other in device.candidates.indices
        where other != waiting && device.candidates[other].isActive && device.candidates[other].wantsWin {
            fail(&device, candidate: other, .lostToHigherPriority(rule.id), at: now)
        }
        let until = armed.map(\.deadline).max() ?? now
        deferred.append(
            DeferredTap(
                event: event(for: rule, session: session, kind: .discrete, now: now), blockingSession: session.id))
        claim(for: rule, session: session, early: false, now: now)
        emit(
            .deferred(ruleID: rule.id, ruleName: rule.name, until: until), session: session.id,
            device: session.deviceID, at: now)
    }

    /// Fires the deferred taps blocked by `sessionID` once no double-tap of that session is
    /// pending any more.
    mutating func releaseDeferred(blockedBy sessionID: UUID, now: Double) {
        guard !pendingTaps.contains(where: { $0.sessionID == sessionID }) else { return }
        let ready = deferred.filter { $0.blockingSession == sessionID }
        guard !ready.isEmpty else { return }
        deferred.removeAll { $0.blockingSession == sessionID }
        for item in ready {
            var event = item.event
            event.timestamp = now
            outputs.append(.gesture(event))
        }
    }

    private mutating func cancelDeferred(blockedBy sessionID: UUID, now: Double) {
        let cancelled = deferred.filter { $0.blockingSession == sessionID }
        deferred.removeAll { $0.blockingSession == sessionID }
        for item in cancelled {
            emit(
                .deferralCancelled(ruleID: item.event.ruleID, ruleName: item.event.ruleName),
                session: item.event.sessionID, device: item.event.deviceID, at: now)
        }
    }

    private mutating func fire(_ device: inout DeviceState, candidate index: Int, kind: GestureEvent.Kind, now: Double)
    {
        guard let session = device.session else { return }
        device.candidates[index].fireCount += 1
        let rule = ruleSet.rules[device.candidates[index].ruleIndex]
        outputs.append(.gesture(event(for: rule, session: session, kind: kind, now: now)))
    }

    private func event(for rule: CompiledRule, session: Session, kind: GestureEvent.Kind, now: Double) -> GestureEvent {
        GestureEvent(
            ruleID: rule.id, ruleName: rule.name, kind: kind, sessionID: session.id, deviceID: session.deviceID,
            timestamp: now, dryRun: context.dryRun || rule.rule.dryRun)
    }

    /// At a press, the highest-scored click candidate for the press's fingers takes the session
    /// (docs/04 §14): every other candidate except the click family fails, and the claim
    /// suppresses clicks, scrolling and gestures. The click candidates keep arbitrating among
    /// themselves (a click waits for a possible double-click).
    mutating func claimPress(_ device: inout DeviceState, now: Double) {
        guard let session = device.session, session.claimedBy == nil, let press = session.presses.last,
            let top = device.candidates.firstIndex(where: {
                let rule = ruleSet.rules[$0.ruleIndex]
                return $0.isActive && rule.kind.isClickFamily && rule.fingers == press.fingers
                    && $0.recognizer.acceptsPress
            })
        else { return }
        let rule = ruleSet.rules[device.candidates[top].ruleIndex]
        for other in device.candidates.indices
        where device.candidates[other].isActive
            && !ruleSet.rules[device.candidates[other].ruleIndex].kind.isClickFamily
        {
            fail(&device, candidate: other, .lostToHigherPriority(rule.id), at: now)
        }
        guard !device.pressClaimed else { return }
        device.pressClaimed = true
        claim(for: rule, session: session, early: true, now: now)
    }

    /// Claims early when the top candidate after settling asks for it (docs/04 §7).
    mutating func claimEarlyIfNeeded(_ device: inout DeviceState) {
        guard !device.claimedEarly, let session = device.session,
            let top = device.candidates.first(where: \.isActive), top.recognizer.claimsEarly
        else { return }
        device.claimedEarly = true
        claim(for: ruleSet.rules[top.ruleIndex], session: session, early: true, now: session.lastFrameTime)
    }

    /// Publishes the suppression flags for `rule` (docs/04 §7). Taps suppress the tap-to-click
    /// pair (only 1- and 2-finger taps make clicks, and only while tap to click is on); tip-taps suppress clicks, scrolling and
    /// system gestures; everything else suppresses scrolling and system gestures.
    private mutating func claim(for rule: CompiledRule, session: Session, early: Bool, now: Double) {
        var state = claim.sessionSerial == session.serial ? claim : .none
        state.clickArmed = claim.clickArmed
        state.claimed = true
        state.sessionSerial = session.serial
        if rule.kind.isClickFamily {
            // The press and its release are swallowed; nothing else of the session may act.
            state.suppressClicks = true
            state.suppressScroll = true
            state.suppressGestures = true
        } else if rule.kind.isTapFamily {
            // Only tap to click turns a 1- or 2-finger tap into a click (docs/09 §4).
            state.suppressClicks = state.suppressClicks || (rule.fingers <= 2 && context.tapToClick)
        } else if case .tipTap = rule.kind {
            // The tapping finger may make a tap-to-click; the resting ones may start a scroll.
            state.suppressClicks = state.suppressClicks || context.tapToClick
            state.suppressScroll = true
            state.suppressGestures = true
        } else {
            state.suppressScroll = true
            state.suppressGestures = true
        }
        claimClearAt = nil
        setClaim(state)
        emit(
            .claimed(ruleID: rule.id, ruleName: rule.name, early: early), session: session.id, device: session.deviceID,
            at: now)
    }
}
