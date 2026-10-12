import ActionKit
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import MTSBridge
import Observation
import SystemIntegration
import TouchCore
import os

extension MagicTouchRuntime {
    // MARK: Engine outputs

    func startConsumer() {
        let stream = engine.outputs
        consumer = Task.detached(priority: .userInitiated) { [weak self] in
            for await output in stream {
                if case .snapshot = output { continue }
                await self?.handle([output])
            }
        }
    }

    func handle(_ outputs: [EngineOutput]) async {
        for output in outputs {
            if options.emitsEngineOutputs { onEvent?(.engine(output)) }
            switch output {
            case .gesture(let event):
                await handleGesture(event)
            case .diagnostic(let diagnostic):
                if case .candidateFailed(_, let name, let reason) = diagnostic.kind {
                    if case .lostToHigherPriority = reason { continue }
                    activity.write("MISSED", "\"\(name)\": \(reason.summary)")
                }
            case .snapshot:
                break
            }
        }
    }

    func handleGesture(_ event: GestureEvent) async {
        guard let rule = rulesByID[event.ruleID] else { return }
        let step: Int?
        switch event.kind {
        case .discrete: step = nil
        case .continuousStep(let amount):
            step = amount
            stepTotals[event.sessionID, default: 0] += amount
        case .continuousBegan:
            stepTotals[event.sessionID] = 0
            return
        case .continuousEnded:
            let total = stepTotals.removeValue(forKey: event.sessionID) ?? 0
            let dryRun = event.dryRun || !options.execute ? " (dry run)" : ""
            activity.write(
                "ENDED", "\"\(rule.name)\" \(total > 0 ? "+" : "")\(total) step(s) → \(rule.action.summary)\(dryRun)")
            return
        }
        let context = ActionContext(
            ruleName: rule.name, fingers: rule.trigger.fingers, gesture: rule.trigger.gesture.typeName, step: step)
        let date = Date()
        if event.dryRun || !options.execute {
            finish(rule: rule, step: step, dryRun: true, report: ActionReport(result: .skipped(.dryRun)), date: date)
            return
        }
        if rule.action.isLongRunning {
            let dispatcher = dispatcher
            pending.append(
                Task { [weak self] in
                    let report = await dispatcher.run(rule: rule, context: context)
                    self?.finish(rule: rule, step: step, dryRun: false, report: report, date: date)
                })
        } else {
            let report = await dispatcher.run(rule: rule, context: context)
            finish(rule: rule, step: step, dryRun: false, report: report, date: date)
        }
    }

    func finish(rule: Rule, step: Int?, dryRun: Bool, report: ActionReport, date: Date) {
        let milliseconds =
            Double(report.duration.components.attoseconds) / 1e15
            + Double(report.duration.components.seconds) * 1000
        let record = TriggerRecord(
            id: UUID(), date: date, ruleID: rule.id, ruleName: rule.name,
            trigger: rule.triggerSummary(zones: ruleSet.zones), gesture: rule.gesturePhrase,
            action: rule.action.summary, kind: step.map { "step \($0 > 0 ? "+" : "")\($0)" } ?? "discrete",
            dryRun: dryRun, result: report.result.summary, ok: report.result.isOK,
            durationMs: dryRun ? nil : milliseconds, details: report.details, output: report.output)
        activity.fired(record)
        recentTriggers = Array(activity.recent.prefix(20))
        statusDirty = true
        onEvent?(.triggered(record))
    }
}
