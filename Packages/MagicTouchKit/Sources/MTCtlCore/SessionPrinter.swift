import ConfigModel
import Foundation
import GestureEngine
import MagicTouchRuntime

/// Prints engine sessions and fired rules for `simulate`, `replay` and `listen` (docs/13 §2).
@MainActor
final class SessionPrinter {
    let json: Bool
    let executing: Bool
    let zones: () -> [Zone]
    /// Actions run (or dry-run): discrete firings plus continuous steps.
    private(set) var fired = 0
    private var firedRules: Set<String> = []
    private var steps = 0
    private var sessionNumbers: [UUID: Int] = [:]
    private var sessionStarts: [UUID: Double] = [:]
    private var snapshots: [UUID: EngineSnapshot] = [:]
    private var count = 0

    init(json: Bool, executing: Bool, zones: @escaping () -> [Zone]) {
        self.json = json
        self.executing = executing
        self.zones = zones
    }

    func handle(_ event: RuntimeEvent) {
        switch event {
        case .engine(let output): handle(output)
        case .triggered(let record): printAction(record)
        case .configLoaded, .stateChanged: break
        }
    }

    private func handle(_ output: EngineOutput) {
        switch output {
        case .snapshot(let snapshot):
            if let id = snapshot.sessionID { snapshots[id] = snapshot }
        case .gesture(let event):
            handle(event)
        case .diagnostic(let diagnostic):
            handle(diagnostic)
        }
    }

    private func handle(_ event: GestureEvent) {
        let number = sessionNumbers[event.sessionID] ?? 0
        let at = sessionStarts[event.sessionID].map { Int(((event.timestamp - $0) * 1000).rounded()) }
        if json {
            var object: [String: Any] = ["event": "recognized", "session": number, "rule": event.ruleName]
            if let at { object["atMs"] = at }
            switch event.kind {
            case .discrete: break
            case .continuousBegan: object["phase"] = "began"
            case .continuousStep(let step): object["step"] = step
            case .continuousEnded: object["phase"] = "ended"
            }
            Console.json(object)
            return
        }
        let when = at.map { " at \($0)ms" } ?? ""
        switch event.kind {
        case .discrete: print("  ✔ \(pad(event.ruleName)) RECOGNIZED\(when)")
        case .continuousBegan: print("  ✔ \(pad(event.ruleName)) BEGAN\(when)")
        case .continuousStep(let step): print("  ↕ \(pad(event.ruleName)) step \(step > 0 ? "+" : "")\(step)\(when)")
        case .continuousEnded: print("  ✔ \(pad(event.ruleName)) ENDED\(when)")
        }
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    private func handle(_ diagnostic: EngineDiagnostic) {
        switch diagnostic.kind {
        case .sessionBegan:
            guard let id = diagnostic.sessionID else { return }
            count += 1
            sessionNumbers[id] = count
            sessionStarts[id] = diagnostic.timestamp
            if json {
                Console.json(["event": "sessionBegan", "session": count])
            } else {
                print("session \(count) began")
            }
        case .sessionEnded(let fingers, let duration, let timedOut):
            let number = diagnostic.sessionID.flatMap { sessionNumbers[$0] } ?? 0
            let snapshot = diagnostic.sessionID.flatMap { snapshots.removeValue(forKey: $0) }
            let zoneNames = (snapshot?.startZoneIDs ?? []).compactMap { id in zones().first { $0.id == id }?.name }
            let excluded = (snapshot?.excluded ?? []).filter {
                if case .invalid = $0.reason { return false }
                return $0.reason != .ruleDisabled
            }
            let milliseconds = Int((duration * 1000).rounded())
            if json {
                Console.json([
                    "event": "sessionEnded", "session": number, "fingers": fingers, "durationMs": milliseconds,
                    "timedOut": timedOut, "startZones": zoneNames,
                    "notCandidates": excluded.map { ["rule": $0.ruleName, "reason": $0.reason.summary] },
                ])
            } else {
                let zoneText = zoneNames.isEmpty ? "" : ", started in \(zoneNames.joined(separator: ", "))"
                print(
                    "session \(number) ended: \(fingers) finger(s), \(milliseconds) ms\(zoneText)"
                        + (timedOut ? ", timed out" : "")
                )
                for rule in excluded { print("  ✕ \(pad(rule.ruleName)) not a candidate: \(rule.reason.summary)") }
            }
        case .candidateFailed(_, let name, let reason):
            let number = diagnostic.sessionID.flatMap { sessionNumbers[$0] } ?? 0
            if json {
                Console.json([
                    "event": "failed", "session": number, "rule": name, "code": reason.code, "reason": reason.summary,
                ])
            } else {
                print("  ✕ \(pad(name)) failed: \(reason.summary)")
            }
        case .claimed(_, let name, let early):
            if !json { print("  ⚑ \(pad(name)) claimed the session\(early ? " (early)" : "")") }
        case .deferred(_, let name, _):
            if !json { print("  … \(pad(name)) waits for a possible double-tap") }
        case .deferralCancelled(_, let name):
            if !json { print("  ✕ \(pad(name)) dropped: the double-tap won") }
        case .pressed, .released:
            handlePress(diagnostic)
        }
    }

    /// A physical press or release (docs/13 §12).
    private func handlePress(_ diagnostic: EngineDiagnostic) {
        let number = diagnostic.sessionID.flatMap { sessionNumbers[$0] } ?? 0
        switch diagnostic.kind {
        case .pressed(let fingers):
            if json {
                Console.json(["event": "press", "session": number, "fingers": fingers])
            } else {
                print("  ▼ PRESS with \(fingers) finger(s)")
            }
        case .released(let held):
            let milliseconds = Int((held * 1000).rounded())
            if json {
                Console.json(["event": "release", "session": number, "heldMs": milliseconds])
            } else {
                print("  ▲ RELEASE after \(milliseconds) ms")
            }
        default:
            break
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    private func printAction(_ record: TriggerRecord) {
        fired += 1
        firedRules.insert(record.ruleName)
        if record.kind != "discrete" { steps += 1 }
        if json {
            var object: [String: Any] = [
                "event": "action", "rule": record.ruleName, "action": record.action, "result": record.result,
                "ok": record.ok, "dryRun": record.dryRun, "details": record.details, "trigger": record.trigger,
            ]
            if let output = record.output { object["output"] = output }
            if let duration = record.durationMs { object["durationMs"] = (duration * 10).rounded() / 10 }
            Console.json(object)
        } else if record.dryRun && !executing {
            print("→ action \(record.action)  [dry run — use --execute to run]")
        } else {
            let detail = record.details.isEmpty ? "" : " — " + record.details.joined(separator: "; ")
            print("→ action \(record.action): \(record.result)\(detail)")
            if let output = record.output { print("  output: \(output)") }
        }
    }

    /// Prints the summary line.
    func printSummary() {
        if json {
            Console.json([
                "event": "summary", "fired": fired, "rules": firedRules.count, "steps": steps, "executed": executing,
                "sessions": count,
            ])
        } else if fired == 0 {
            print("✘ no rule fired (\(count) session\(count == 1 ? "" : "s"))")
        } else {
            let rules = firedRules.count
            let stepText = steps > 0 ? ", \(steps) step\(steps == 1 ? "" : "s")" : ""
            print("✔ \(rules) rule\(rules == 1 ? "" : "s") fired\(stepText)\(executing ? "" : " (dry run)")")
        }
    }

    private func pad(_ name: String) -> String {
        name.count >= 18 ? name : name.padding(toLength: 18, withPad: " ", startingAt: 0)
    }
}
