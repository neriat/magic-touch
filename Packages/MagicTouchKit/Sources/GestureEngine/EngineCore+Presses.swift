import ConfigModel
import Foundation
import TouchCore

/// Physical presses (docs/04 §14): which session a press belongs to, and when the event tap
/// should swallow one (`ClaimState.clickArmed`).
extension EngineCore {
    /// A press goes to the device whose session has contacts down; with several, to the one
    /// whose contact landed last. A press with no contacts down (tap to click) is ignored.
    mutating func press(at now: Double) {
        let pressed = devices.compactMap { id, device -> (UInt64, Double)? in
            guard let session = device.session, session.contactCount > 0, !session.isPressed else { return nil }
            let landed = session.activeIDs.compactMap { session.contacts[$0]?.startTime }.max() ?? session.startTime
            return (id, landed)
        }
        guard let id = pressed.max(by: { ($0.1, $0.0) < ($1.1, $1.0) })?.0, var device = devices[id],
            var session = device.session
        else { return }
        if session.pendingCount > 0 && session.pendingCount != session.fingerCount {
            // A press settles the count at once: the fingers are clearly down.
            let previous = tracker.settle(&session, to: session.pendingCount, since: session.pendingSince)
            device.session = session
            selectCandidates(&device, previousCount: previous)
            if session.maxFingerCount != device.tapSelectionCount { selectTapCandidates(&device) }
            guard let settled = device.session else { return }
            session = settled
        }
        var positions: [Int32: SIMD2<Float>] = [:]
        for contact in session.activeIDs { positions[contact] = session.contacts[contact]?.position }
        session.presses.append(
            Press(
                downTime: now, upTime: nil, fingers: session.contactCount,
                centroid: session.features.centroid * session.scale, startPositions: positions))
        device.session = session
        emit(.pressed(fingers: session.contactCount), session: session.id, device: id, at: now)
        // A click is not a tap.
        for index in device.candidates.indices
        where device.candidates[index].isActive && ruleSet.rules[device.candidates[index].ruleIndex].kind.failsOnPress {
            fail(&device, candidate: index, .clicked, at: now)
        }
        claimPress(&device, now: now)
        advance(&device, now: max(now, session.lastFrameTime))
        devices[id] = device
    }

    mutating func release(at now: Double) {
        for id in devices.keys.sorted() {
            guard var device = devices[id], var session = device.session, session.isPressed,
                let last = session.presses.indices.last
            else { continue }
            session.presses[last].upTime = max(now, session.presses[last].downTime)
            device.session = session
            emit(.released(held: now - session.presses[last].downTime), session: session.id, device: id, at: now)
            advance(&device, now: max(now, session.lastFrameTime))
            devices[id] = device
        }
    }

    /// Whether a press on this device right now would be used by a click rule: the event tap
    /// then swallows it (docs/04 §14).
    func isClickArmed(_ device: DeviceState) -> Bool {
        guard let session = device.session, !session.ignored else { return false }
        let count = session.contactCount
        guard (1...5).contains(count) else { return false }
        func usable(_ candidate: Candidate) -> Bool {
            let rule = ruleSet.rules[candidate.ruleIndex]
            return rule.kind.isClickFamily && rule.fingers == count && candidate.recognizer.acceptsPress
        }
        if let owner = session.claimedBy {
            return device.candidates.contains {
                $0.outcome == .won && ruleSet.rules[$0.ruleIndex].id == owner && usable($0)
            }
        }
        if device.candidates.contains(where: { $0.isActive && usable($0) }) { return true }
        // Before the count settles, a click rule for the raw count joins at the press.
        guard count != session.fingerCount, !device.pressClaimed else { return false }
        return ruleSet.rulesByFingers[count].contains { index in
            ruleSet.rules[index].kind.isClickFamily && !device.candidates.contains { $0.ruleIndex == index }
                && exclusion(ruleIndex: index, session: session, tapFamily: true, count: count) == nil
        }
    }

    /// Publishes ``ClaimState/clickArmed`` when it changed.
    mutating func publishClickArmed() {
        let armed = devices.values.contains { isClickArmed($0) }
        guard armed != claim.clickArmed else { return }
        var state = claim
        state.clickArmed = armed
        setClaim(state)
    }
}
