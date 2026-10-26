import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import MagicTouchRuntime
import TouchScript

/// What "Test this rule" found.
public enum RuleTestOutcome: Sendable, Hashable {
    /// The rule fired (with the number of continuous steps, if any).
    case fired(steps: Int)
    /// The rule's recognizer failed, with the reason.
    case failed(String)
    /// Another rule took the gesture.
    case otherRuleFired(String)
    /// Nothing happened, with a hint.
    case nothing(String)
    /// The gesture cannot be simulated.
    case unavailable(String)

    /// Whether the rule fired.
    public var succeeded: Bool {
        if case .fired = self { return true }
        return false
    }

    /// The line shown under the Test button.
    public var message: String {
        switch self {
        case .fired(let steps): steps > 0 ? "Would fire (\(steps) steps)" : "Would fire"
        case .failed(let reason): "Did not fire: \(reason)"
        case .otherRuleFired(let name): "\"\(name)\" would fire instead"
        case .nothing(let hint): "Did not fire: \(hint)"
        case .unavailable(let reason): reason
        }
    }
}

/// "Test this rule" (docs/07 §3.2): plays the rule's gesture through the real engine in dry
/// run, in process, the way `mtctl simulate` does, and reports whether the rule would fire.
/// Every other rule of the file takes part, so a rule that loses to another one says so.
@MainActor
public enum RuleTester {
    // swiftlint:disable cyclomatic_complexity
    /// The synthetic gesture for `rule`, or `nil` when it cannot be simulated.
    public static func phrase(for rule: Rule, thresholds: Thresholds, start: (Double, Double)) -> GesturePhrase? {
        let fingers = rule.trigger.fingers
        let motion: GesturePhrase.Motion
        switch rule.trigger.gesture {
        case .tap: motion = .tap
        case .doubleTap: motion = .doubleTap
        case .longPress: motion = .longPress
        case .swipe(let direction): motion = .swipe(direction)
        case .edgeSwipe(let edge, let direction): motion = .edgeSwipe(edge: edge, direction: direction)
        case .slide(let axis, _):
            let distance = min(0.4, max(0.25, thresholds.slideActivation + 3 * thresholds.slideStep))
            let direction: Direction =
                axis == .vertical ? (start.1 > 0.5 ? .down : .up) : (start.0 > 0.5 ? .left : .right)
            motion = .slide(direction, distance: distance)
        case .pinch(let direction, _): motion = .pinch(direction)
        case .rotate(let direction, _): motion = .rotate(direction, degrees: max(45, thresholds.rotateMinAngleDeg + 15))
        case .tipTap(let side): motion = .tipTap(side)
        case .click: motion = .click
        case .doubleClick: motion = .doubleClick
        case .longClick: motion = .longClick
        case .unsupported: return nil
        }
        return GesturePhrase(fingers: fingers, motion: motion)
    }
    // swiftlint:enable cyclomatic_complexity

    /// Where the gesture starts: the centre of the rule's zone, or of the pad.
    public static func startPoint(for rule: Rule, zones: [Zone]) -> (Double, Double) {
        guard let zone = ZoneLookup.zone(rule.trigger.zoneID, in: zones) else {
            return (0.5, 0.5)
        }
        return (zone.rect.x + zone.rect.width / 2, zone.rect.y + zone.rect.height / 2)
    }

    /// The app to pretend is frontmost so the rule's profile applies.
    public static func frontmost(for profile: Profile?) -> String {
        if case .apps(let include) = profile?.scope, let first = include.first { return first }
        return "com.magictouch.rule-test"
    }

    /// Tests rule `ruleID` of `snapshot`. The rule is turned on for the test if it is off. The
    /// gesture starts at `start`, or at the centre of the rule's zone.
    public static func test(ruleID: UUID, in snapshot: EditorSnapshot, start: (Double, Double)? = nil) async
        -> RuleTestOutcome
    {
        guard let rule = snapshot.entry(for: ruleID)?.rule else { return .unavailable("Save the rule first") }
        let config = snapshot.config
        let profile = config.profiles.first { $0.id == rule.profileID }
        let thresholds = rule.trigger.thresholds?.applied(to: config.settings.thresholds) ?? config.settings.thresholds
        let start = start ?? startPoint(for: rule, zones: config.zones)
        guard let phrase = phrase(for: rule, thresholds: thresholds, start: start) else {
            return .unavailable("This gesture can't be simulated")
        }
        if case .tipTap = rule.trigger.gesture, rule.trigger.fingers < 2 {
            return .unavailable("A tip-tap needs at least 2 fingers")
        }
        let data: Data
        do {
            data = try RuleEdits.setEnabled(true, ruleIDs: [ruleID], in: snapshot)
        } catch {
            return .unavailable(error.description)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "MagicTouchRuleTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            return .unavailable("Could not prepare the test: \(error.localizedDescription)")
        }
        let longPressHold = max(0, thresholds.longPressDuration + 0.15 - GesturePhrase.longPressDuration)
        let holdMs = rule.trigger.gesture.typeName == "longPress" ? longPressHold * 1000 : 0
        let pressMs = rule.trigger.gesture.typeName == "longClick" ? (thresholds.longClickDuration + 0.1) * 1000 : nil
        let inputs = phrase.script(start: start, options: .init(holdMs: holdMs, pressMs: pressMs)).inputs()
        var options = MagicTouchRuntime.Options(
            configURL: url, source: .manual, execute: false, frontmostOverride: frontmost(for: profile),
            emitsEngineOutputs: true)
        options.systemGestures = { [] }
        let runtime = MagicTouchRuntime(options: options)
        let collector = Collector(ruleID: ruleID)
        runtime.onEvent = { collector.handle($0) }
        await runtime.start()
        await runtime.setDeviceTraits([1: TouchScript.Device.builtIn16.traits])
        await runtime.play(
            inputs: inputs, drain: max(1.0, max(thresholds.doubleTapInterval, thresholds.doubleClickInterval) + 0.5))
        runtime.stop()
        var outcome = collector.outcome(names: Dictionary(config.rules.map { ($0.id, $0.name) }) { first, _ in first })
        if !outcome.succeeded, profile?.enabled == false {
            outcome = .nothing("its profile \"\(profile?.name ?? "")\" is turned off")
        }
        return outcome
    }

    /// Collects the engine outputs about the tested rule.
    @MainActor
    final class Collector {
        let ruleID: UUID
        var fired = false
        var steps = 0
        var failures: [FailReason] = []
        var others: [String] = []

        init(ruleID: UUID) {
            self.ruleID = ruleID
        }

        func handle(_ event: RuntimeEvent) {
            guard case .engine(let output) = event else { return }
            switch output {
            case .gesture(let gesture):
                guard gesture.ruleID == ruleID else {
                    if !others.contains(gesture.ruleName) { others.append(gesture.ruleName) }
                    return
                }
                fired = true
                if case .continuousStep(let amount) = gesture.kind { steps += abs(amount) }
            case .diagnostic(let diagnostic):
                if case .candidateFailed(let id, _, let reason) = diagnostic.kind, id == ruleID {
                    failures.append(reason)
                }
            case .snapshot:
                break
            }
        }

        func outcome(names: [UUID: String]) -> RuleTestOutcome {
            if fired { return .fired(steps: steps) }
            if let other = others.first { return .otherRuleFired(other) }
            if let failure = failures.first {
                if case .lostToHigherPriority(let winner) = failure {
                    return .otherRuleFired(names[winner] ?? "another rule")
                }
                return .failed(failure.summary)
            }
            return .nothing("no candidate — check the finger count, zone and profile")
        }
    }
}
