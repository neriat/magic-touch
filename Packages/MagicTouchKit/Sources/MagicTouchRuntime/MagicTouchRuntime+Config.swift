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
    // MARK: Config

    func apply(_ update: ConfigUpdate) {
        configError = update.error
        if update.createdDefault { activity.write("CONFIG", "Created default config at \(options.configURL.path)") }
        if let error = update.error {
            let kept = update.snapshot != nil ? " — keeping the last valid rules" : ""
            activity.raise(
                Issue(
                    id: "config.file", severity: .error, message: "Config file invalid\(kept): \(error.description)",
                    fixHint: "edit \(options.configURL.path), or run mtctl validate", fix: .openConfig))
        } else if activity.clear("config.file") {
            // Cleared below with the other state.
        }
        if update.changed, let snapshot = update.snapshot {
            self.snapshot = snapshot
            ruleSet = CompiledRuleSet(config: snapshot.config)
            rulesByID = Dictionary(snapshot.config.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ruleSet = ruleSet
            let engine = engine
            Task { await engine.update(ruleSet: ruleSet) }
            activity.level = snapshot.config.settings.logLevel
            let disabled = Set(snapshot.config.settings.disabledDeviceIDs)
            if let deviceManager, deviceManager.disabledDeviceIDs != disabled {
                // Detaches or re-attaches callbacks only; devices are never stopped (docs/03 §5.1).
                deviceManager.disabledDeviceIDs = disabled
                activity.write("STATE", "Turned-off trackpads: \(disabled.isEmpty ? "none" : "\(disabled.count)")")
            }
            logConfig(snapshot, kind: update.kind)
            if update.createdDefault { logStarterDecisions() }
            refreshConflicts()
            pushContext()
            updateKeyMonitor()
            logProfilesIfChanged()
        }
        stateChanged()
        onEvent?(.configLoaded(update))
    }

    func logConfig(_ snapshot: ConfigSnapshot, kind: ConfigUpdate.Kind) {
        let loaded = snapshot.loaded
        let verb = kind == .initial ? "Loaded" : "Reloaded"
        var source = options.configURL.lastPathComponent
        if case .backup(let url) = snapshot.source { source = "backup \(url.lastPathComponent)" }
        let unavailable = ruleSet.invalid
        let enabled = snapshot.config.rules.filter(\.enabled).count
        var summary = "\(verb) \(source): \(loaded.totalRules) rules (\(enabled) enabled"
        if !loaded.skippedRules.isEmpty {
            let names = loaded.skippedRules.prefix(3).map { "\"\($0.name)\" — \($0.message)" }.joined(separator: "; ")
            summary += ", \(loaded.skippedRules.count) invalid: \(names)"
        }
        summary += ")"
        activity.write("CONFIG", summary)
        for rule in unavailable {
            activity.write("CONFIG", "\"\(rule.name)\": skipped (\(rule.message))")
        }
        for issue in loaded.issues { activity.write("CONFIG", issue.description) }
        if loaded.skippedRules.isEmpty {
            activity.clear("config.rules")
        } else {
            let names = loaded.skippedRules.map { "\"\($0.name)\"" }.joined(separator: ", ")
            activity.raise(
                Issue(
                    id: "config.rules", severity: .warning,
                    message: "Config: \(loaded.skippedRules.count) invalid rule(s) skipped: \(names)",
                    fixHint: "run mtctl validate", fix: .openConfig))
        }
    }
}
