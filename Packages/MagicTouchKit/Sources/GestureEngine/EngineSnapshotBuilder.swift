import ConfigModel
import Foundation

/// Builds the Playground snapshot (docs/08 §3).
extension EngineCore {
    /// Emits a snapshot of the device's session.
    mutating func emitSnapshot(of device: DeviceState, active: Bool = true) {
        guard let session = device.session else { return }
        let features = session.features
        var startZones: [UUID] = []
        for (index, zone) in ruleSet.zones.enumerated() where features.startZoneHits & (1 << UInt64(index)) != 0 {
            startZones.append(zone.id)
        }
        let candidates = device.candidates.map { candidate in
            let rule = ruleSet.rules[candidate.ruleIndex]
            return CandidateSnapshot(
                id: rule.id, ruleName: rule.name, score: candidate.score, state: candidate.displayState,
                progress: candidate.recognizer.progress, fireCount: candidate.fireCount,
                isWaiting: candidate.isActive && candidate.wantsWin)
        }
        let snapshot = EngineSnapshot(
            deviceID: session.deviceID, sessionID: session.id, timestamp: session.lastFrameTime, isActive: active,
            fingerCount: session.fingerCount, maxFingerCount: session.maxFingerCount,
            contactCount: session.contactCount, centroid: features.centroid, startCentroid: features.startCentroid,
            translation: features.translation,
            spreadRatio: features.startSpread > 0 ? features.spread / features.startSpread : 1,
            rotation: features.rotation, duration: features.duration, startZoneIDs: startZones,
            claimedBy: session.claimedBy, candidates: candidates, excluded: device.excluded)
        outputs.append(.snapshot(snapshot))
    }
}
