import ConfigModel
import Foundation
import TouchCore

/// Per-device tracking state: the open session plus contacts that are excluded from counting
/// until they lift (palms and contacts in the bottom ignore margin).
struct DeviceState {
    var session: Session?
    var excludedIDs: Set<Int32> = []
    /// The session's candidates, sorted by score (highest first).
    var candidates: [Candidate] = []
    /// The rules that are not candidates, and why.
    var excluded: [ExcludedRule] = []
    /// The maximum finger count the tap-family candidates were selected for.
    var tapSelectionCount = 0
    /// Whether an early claim was made for this session.
    var claimedEarly = false
    /// Whether a click rule took the session at a press (docs/04 §14): only click-family
    /// candidates remain.
    var pressClaimed = false
}

/// Opens, updates and closes sessions (docs/04 §2–3). Pure value logic; the engine core calls it.
struct SessionTracker {
    let zones: [Zone]
    let thresholds: Thresholds
    let palmRejection: Bool

    /// The zones that contain `point`, as a bit mask.
    func zoneMask(of point: SIMD2<Float>) -> UInt64 {
        var mask: UInt64 = 0
        for (index, zone) in zones.enumerated() where zone.rect.contains(x: Double(point.x), y: Double(point.y)) {
            mask |= 1 << UInt64(index)
        }
        return mask
    }

    /// Whether a touching contact is a palm.
    func isPalm(_ touch: TouchPoint) -> Bool {
        palmRejection
            && (Double(touch.size) > thresholds.palmSizeThreshold
                || Double(touch.majorAxis) > thresholds.palmAxisThreshold)
    }

    /// Splits a frame into the counted touching contacts and the IDs that lifted, and updates the
    /// device's excluded set. Hovering contacts are ignored.
    func classify(
        _ frame: TouchFrame, device: inout DeviceState, traits: DeviceTraits
    ) -> (counted: [TouchPoint], lifted: [TouchPoint]) {
        var counted: [TouchPoint] = []
        var lifted: [TouchPoint] = []
        var present: Set<Int32> = []
        let known = device.session?.contacts
        for touch in frame.touches {
            switch touch.phase {
            case .hovering:
                continue
            case .ended:
                if known?[touch.id] != nil { lifted.append(touch) }
                continue
            case .began, .moved, .stationary:
                present.insert(touch.id)
            }
            if device.excludedIDs.contains(touch.id) { continue }
            let isNew = known?[touch.id] == nil
            let inIgnoreMargin =
                isNew && traits.isBuiltIn && thresholds.edgeIgnoreMargin > 0
                && Double(touch.position.y) < thresholds.edgeIgnoreMargin
            if isPalm(touch) || inIgnoreMargin {
                device.excludedIDs.insert(touch.id)
                if !isNew { lifted.append(touch) }  // a finger that turned into a palm stops counting
                continue
            }
            counted.append(touch)
        }
        device.excludedIDs.formIntersection(present)
        return (counted, lifted)
    }

    /// Applies a frame's contacts to a session and recomputes the features.
    func apply(counted: [TouchPoint], lifted: [TouchPoint], at time: Double, to session: inout Session) {
        let scale = session.scale
        for touch in counted {
            if var track = session.contacts[touch.id], track.endTime == nil {
                session.features.maxDisplacement = max(
                    session.features.maxDisplacement, length((touch.position - track.startPosition) * scale))
                track.pathLength += length((touch.position - track.position) * scale)
                track.position = touch.position
                track.velocity = touch.velocity
                track.maxSize = max(track.maxSize, touch.size)
                session.contacts[touch.id] = track
            } else {
                session.contacts[touch.id] = ContactTrack(
                    id: touch.id, startTime: time, startPosition: touch.position,
                    startZoneMask: zoneMask(of: touch.position), position: touch.position, velocity: touch.velocity,
                    pathLength: 0, maxSize: touch.size, endTime: nil, isPalm: false)
            }
        }
        let countedIDs = Set(counted.map(\.id))
        for touch in lifted where !countedIDs.contains(touch.id) {
            session.contacts[touch.id]?.endTime = time
            if touch.phase == .ended { session.contacts[touch.id]?.position = touch.position }
        }
        // Contacts that vanished without an ended phase (a missed frame) lift too.
        for id in session.activeIDs where !countedIDs.contains(id) && session.contacts[id]?.endTime == nil {
            session.contacts[id]?.endTime = time
        }
        updateFeatures(counted: counted, at: time, session: &session)
        if let last = session.presses.indices.last, session.presses[last].isHeld {
            var moved = session.presses[last].movement
            for touch in counted {
                guard let start = session.presses[last].startPositions[touch.id] else { continue }
                moved = max(moved, length((touch.position - start) * scale))
            }
            session.presses[last].movement = moved
        }
    }

    private func updateFeatures(counted: [TouchPoint], at time: Double, session: inout Session) {
        let scale = session.scale
        session.lastFrameTime = time
        session.features.duration = time - session.startTime
        let ids = counted.map(\.id).sorted()
        session.maxFingerCount = max(session.maxFingerCount, ids.count)
        guard !counted.isEmpty else {
            session.activeIDs = []
            return
        }
        var sum = SIMD2<Float>.zero
        var zoneHits = UInt64.max
        for touch in counted {
            sum += touch.position
            zoneHits &= zoneMask(of: touch.position)
        }
        let centroid = sum / Float(counted.count)
        var spread: Float = 0
        for touch in counted { spread += length((touch.position - centroid) * scale) }
        spread /= Float(counted.count)

        var features = session.features
        let rebased = ids != session.activeIDs
        if rebased {
            // Re-base, so a finger landing or lifting does not make the centroid, the scale or
            // the rotation jump.
            session.translationBase = features.translation
            session.centroidBase = centroid * scale
            session.scaleBase = features.scale
            session.rotationBase = features.rotation
            features.startSpread = spread
            if session.activeIDs.isEmpty && session.countHistory.isEmpty { features.startCentroid = centroid }
            session.activeIDs = ids
        }
        features.centroid = centroid
        features.translation = session.translationBase + (centroid * scale - session.centroidBase)
        features.spread = spread
        if counted.count >= 2 && features.startSpread > 1e-5 {
            features.scale = session.scaleBase * spread / features.startSpread
        }
        features.rotation += rotationDelta(counted: counted, centroid: centroid, session: &session, rebased: rebased)
        features.currentZoneHits = zoneHits
        session.features = features
    }

    /// The mean angle change (degrees, counter-clockwise positive) of the contacts around the
    /// centroid since the previous frame, unwrapped. Zero when the contacts changed or fewer
    /// than two are down.
    private func rotationDelta(
        counted: [TouchPoint], centroid: SIMD2<Float>, session: inout Session, rebased: Bool
    ) -> Float {
        guard counted.count >= 2 else {
            session.lastAngles = [:]
            return 0
        }
        let scale = session.scale
        var angles: [Int32: Float] = [:]
        angles.reserveCapacity(counted.count)
        var sum: Float = 0
        var samples = 0
        for touch in counted {
            let vector = (touch.position - centroid) * scale
            guard length(vector) > 1e-4 else { continue }
            let angle = atan2(vector.y, vector.x)
            angles[touch.id] = angle
            guard !rebased, let previous = session.lastAngles[touch.id] else { continue }
            var delta = angle - previous
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            sum += delta
            samples += 1
        }
        session.lastAngles = angles
        return samples > 0 ? sum / Float(samples) * 180 / .pi : 0
    }

    /// Records a change of the raw count, so the settle window restarts.
    func noteCount(of session: inout Session) {
        if session.activeIDs.count != session.pendingCount {
            session.pendingCount = session.activeIDs.count
            session.pendingSince = session.lastFrameTime
        }
    }

    /// Settles the finger count once it held for `settleTime` (docs/04 §3). Returns the previous
    /// settled count when the settled count changed.
    func settleIfDue(_ session: inout Session, now: Double) -> Int? {
        let count = session.pendingCount
        guard count > 0, count != session.fingerCount,
            now - session.pendingSince >= thresholds.settleTime - 1e-6
        else { return nil }
        return settle(&session, to: count, since: session.pendingSince)
    }

    /// Sets the settled count and the start-zone features. Returns the previous count.
    @discardableResult
    func settle(_ session: inout Session, to count: Int, since: Double) -> Int {
        let previous = session.fingerCount
        session.fingerCount = count
        session.settledSince = since
        if session.countHistory.isEmpty && !session.activeIDs.isEmpty {
            session.features.startCentroid = session.features.centroid
        }
        session.countHistory.append((since, count))
        var startHits = UInt64.max
        let ids = session.activeIDs.isEmpty ? Array(session.contacts.keys) : session.activeIDs
        for id in ids { startHits &= session.contacts[id]?.startZoneMask ?? 0 }
        session.features.startZoneHits = ids.isEmpty ? 0 : startHits
        session.features.centroidZoneHits = zoneMask(of: session.features.centroid)
        return previous
    }
}

/// The length of a vector.
func length(_ vector: SIMD2<Float>) -> Float {
    (vector * vector).sum().squareRoot()
}
