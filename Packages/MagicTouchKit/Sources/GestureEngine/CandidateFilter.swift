import ConfigModel
import Foundation

/// Candidate filtering (docs/04 §4) and profile resolution (docs/04 §8).
extension EngineCore {
    /// Which rules may run in `context`: `nil` for an active rule, otherwise why it is not.
    /// Covers the switches, rule and profile flags, profile scopes and shadowing. Finger count,
    /// zone and edge are checked per session.
    static func activation(of ruleSet: CompiledRuleSet, in context: EngineContext) -> [ExclusionReason?] {
        let rules = ruleSet.rules
        guard context.enabled, !context.paused else { return rules.map { _ in .engineDisabled } }
        let app = context.frontmostBundleID
        if let app,
            ruleSet.profiles.contains(where: { profile in
                guard profile.enabled, case .disableIn(let apps) = profile.scope else { return false }
                return apps.contains(app)
            })
        {
            return rules.map { _ in .disabledInApp(bundleID: app) }
        }
        var result: [ExclusionReason?] = rules.map { scopeExclusion(of: $0, app: app) }
        // An active app-specific rule shadows an active global rule with the identical trigger.
        for (index, rule) in rules.enumerated() where result[index] == nil && !rule.profile.scope.isAppSpecific {
            let shadow = rules.indices.first { other in
                result[other] == nil && rules[other].profile.scope.isAppSpecific
                    && rules[other].fingers == rule.fingers
                    && rules[other].rule.trigger.zoneID == rule.rule.trigger.zoneID
                    && rules[other].rule.trigger.gesture == rule.rule.trigger.gesture
            }
            if let shadow { result[index] = .shadowed(by: rules[shadow].id) }
        }
        return result
    }

    /// Why a rule is inactive because of its own flag, its profile's flag or its profile's scope.
    private static func scopeExclusion(of rule: CompiledRule, app: String?) -> ExclusionReason? {
        if !rule.rule.enabled { return .ruleDisabled }
        if !rule.profile.enabled { return .profileDisabled(profile: rule.profile.name) }
        switch rule.profile.scope {
        case .global(let exclude), .disableIn(apps: let exclude):
            if let app, exclude.contains(app) { return .profileNotActive(profile: rule.profile.name) }
        case .apps(let include):
            guard let app, include.contains(app) else { return .profileNotActive(profile: rule.profile.name) }
        }
        return nil
    }

    /// Re-selects candidates after the settled count changed (docs/04 §3): non-tap candidates for
    /// the old count fail with `fingerCountChanged`, and rules for the new count join.
    mutating func selectCandidates(_ device: inout DeviceState, previousCount: Int) {
        guard let session = device.session, session.claimedBy == nil else { return }
        let count = session.fingerCount
        for index in device.candidates.indices where device.candidates[index].isActive {
            let rule = ruleSet.rules[device.candidates[index].ruleIndex]
            guard !rule.kind.isTapFamily, rule.selectionFingers != count else { continue }
            if count < previousCount && device.candidates[index].recognizer.toleratesLift { continue }
            // A tip-tap survives its tapping finger landing and lifting.
            if case .tipTap = rule.kind, count == rule.fingers { continue }
            fail(
                &device, candidate: index, .fingerCountChanged(from: previousCount, to: count),
                at: session.lastFrameTime)
        }
        if (1...5).contains(count) {
            for ruleIndex in ruleSet.rulesByFingers[count]
            where !ruleSet.rules[ruleIndex].kind.isTapFamily
                && (!device.pressClaimed || ruleSet.rules[ruleIndex].kind.isClickFamily)
            {
                addCandidate(&device, ruleIndex: ruleIndex, session: session, tapFamily: false)
            }
        }
        claimEarlyIfNeeded(&device)
        rebuildExcluded(&device)
    }

    /// Selects tap-family candidates against the maximum simultaneous count (docs/04 §4).
    mutating func selectTapCandidates(_ device: inout DeviceState) {
        guard let session = device.session else { return }
        let count = session.maxFingerCount
        device.tapSelectionCount = count
        guard session.claimedBy == nil else { return }
        for index in device.candidates.indices where device.candidates[index].isActive {
            let rule = ruleSet.rules[device.candidates[index].ruleIndex]
            guard rule.kind.isTapFamily, rule.fingers != count else { continue }
            fail(
                &device, candidate: index, .fingerCountChanged(from: rule.fingers, to: count), at: session.lastFrameTime
            )
        }
        if (1...5).contains(count) && !device.pressClaimed {
            for ruleIndex in ruleSet.rulesByFingers[count] where ruleSet.rules[ruleIndex].kind.isTapFamily {
                addCandidate(&device, ruleIndex: ruleIndex, session: session, tapFamily: true)
            }
        }
        rebuildExcluded(&device)
    }

    private mutating func addCandidate(_ device: inout DeviceState, ruleIndex: Int, session: Session, tapFamily: Bool) {
        guard !device.candidates.contains(where: { $0.ruleIndex == ruleIndex }),
            exclusion(ruleIndex: ruleIndex, session: session, tapFamily: tapFamily) == nil
        else { return }
        let rule = ruleSet.rules[ruleIndex]
        // After a press, a tap can no longer happen in this session.
        if rule.kind.failsOnPress && !session.presses.isEmpty { return }
        let firstTap =
            rule.kind == .doubleTap || rule.kind == .doubleClick
            ? pendingTaps.last { $0.ruleID == rule.id && $0.deviceID == session.deviceID } : nil
        let candidate = Candidate(
            ruleIndex: ruleIndex, score: rule.score,
            recognizer: .make(
                for: rule, session: session,
                firstTap: firstTap.flatMap {
                    session.startTime <= $0.deadline + 1e-9 ? $0 : nil
                }))
        // Keep the list sorted by score (highest first); ties keep rule order.
        let position =
            device.candidates.firstIndex {
                $0.score < candidate.score || ($0.score == candidate.score && $0.ruleIndex > ruleIndex)
            } ?? device.candidates.endIndex
        device.candidates.insert(candidate, at: position)
    }

    /// Why `ruleIndex` is not a candidate for `session`, or `nil` if it is one.
    /// `count` replaces the session's count (the raw count of a press before it settles).
    func exclusion(ruleIndex: Int, session: Session, tapFamily: Bool, count: Int? = nil) -> ExclusionReason? {
        if let reason = activation[ruleIndex] { return reason }
        if session.ignored { return .ignoredAfterTyping }
        let rule = ruleSet.rules[ruleIndex]
        let count = count ?? (tapFamily ? session.maxFingerCount : session.fingerCount)
        if rule.selectionFingers != count { return .fingers(expected: rule.selectionFingers, actual: count) }
        if case .edgeSwipe(let edge, _) = rule.kind {
            let atEdge = EdgeSwipeRecognizer.isAtEdge(session, edge: edge, width: rule.thresholds.edgeWidth)
            return atEdge ? nil : .notAtEdge(edge)
        }
        guard let zoneIndex = rule.zoneIndex, let zone = rule.zone else { return nil }
        let bit: UInt64 = 1 << UInt64(zoneIndex)
        switch rule.rule.trigger.zoneMode {
        case .start, .stay:
            let starts = tapFamily ? session.allContactsStartZoneMask : session.features.startZoneHits
            return starts & bit != 0 ? nil : .startedOutsideZone(zone: zone.name)
        case .centroid:
            let centroid =
                tapFamily
                ? TapChecks.tapCentroid(of: session) / session.scale : session.features.centroid
            return tracker.zoneMask(of: centroid) & bit != 0 ? nil : .centroidOutsideZone(zone: zone.name)
        }
    }

    /// Rebuilds the "not candidates" list (`mtctl` prints it at session end).
    mutating func rebuildExcluded(_ device: inout DeviceState) {
        guard let session = device.session else { return }
        let selected = Set(device.candidates.map(\.ruleIndex))
        var excluded = ruleSet.invalid.map { ExcludedRule(id: $0.id, ruleName: $0.name, reason: .invalid($0.message)) }
        for (index, rule) in ruleSet.rules.enumerated() where !selected.contains(index) {
            let reason =
                exclusion(ruleIndex: index, session: session, tapFamily: rule.kind.isTapFamily)
                ?? .fingers(expected: rule.selectionFingers, actual: session.fingerCount)
            excluded.append(ExcludedRule(id: rule.id, ruleName: rule.name, reason: reason))
        }
        device.excluded = excluded
    }

    /// Fails a `.stay` candidate whose contacts left the zone.
    func leftStayZone(_ candidate: Candidate, session: Session) -> Bool {
        let rule = ruleSet.rules[candidate.ruleIndex]
        guard rule.rule.trigger.zoneMode == .stay, let zoneIndex = rule.zoneIndex, session.contactCount > 0 else {
            return false
        }
        if case .edgeSwipe = rule.kind { return false }
        return session.features.currentZoneHits & (1 << UInt64(zoneIndex)) == 0
    }
}

/// Which profiles apply to an app (docs/04 §8), for the status file, `mtctl doctor` and the log.
public struct ProfileActivity: Sendable, Hashable, Codable {
    /// The app (bundle ID), or `nil` when unknown.
    public var app: String?
    /// The enabled profiles whose rules run in the app: app-specific ones first, then global.
    public var active: [String]
    /// The enabled "disable in apps" profile that turns every gesture off in the app, if any.
    public var disabledBy: String?

    /// Creates an activity description.
    public init(app: String?, active: [String], disabledBy: String? = nil) {
        self.app = app
        self.active = active
        self.disabledBy = disabledBy
    }

    /// "Safari, Default", or why there is none.
    public var summary: String {
        if let disabledBy { return "none — gestures are off in this app (profile \"\(disabledBy)\")" }
        return active.isEmpty ? "none" : active.joined(separator: ", ")
    }
}

extension CompiledRuleSet {
    /// The profiles that apply when `app` is frontmost, resolved like the engine does
    /// (docs/04 §8): app-scoped profiles that include the app, then global profiles that don't
    /// exclude it; an enabled "disable in apps" profile that lists the app turns everything off.
    public func profileActivity(frontmost app: String?) -> ProfileActivity {
        let enabled = profiles.filter(\.enabled)
        if let app,
            let blocker = enabled.first(where: {
                if case .disableIn(let apps) = $0.scope { return apps.contains(app) }
                return false
            })
        {
            return ProfileActivity(app: app, active: [], disabledBy: blocker.name)
        }
        var specific: [String] = []
        var global: [String] = []
        for profile in enabled {
            switch profile.scope {
            case .apps(let include):
                if let app, include.contains(app) { specific.append(profile.name) }
            case .global(let exclude), .disableIn(apps: let exclude):
                if app.map({ !exclude.contains($0) }) ?? true { global.append(profile.name) }
            }
        }
        return ProfileActivity(app: app, active: specific + global)
    }
}
