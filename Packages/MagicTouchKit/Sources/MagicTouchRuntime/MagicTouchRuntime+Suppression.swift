import ActionKit
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import SystemIntegration
import TouchCore

extension MagicTouchRuntime {
    // MARK: Event tap (docs/09 §3)

    /// Starts the event tap once Accessibility is granted. If the tap cannot be created while
    /// the app is trusted, raises "Relaunch to finish enabling" (docs/09 §1).
    func startSuppressorIfPossible() {
        guard let suppressor, !suppressor.isRunning, permissions.isAccessibilityGranted else { return }
        let state = suppressor.start()
        switch state {
        case .running:
            activity.clear("eventTap")
            activity.write("STATE", "Event tap \(state.description): scroll, gestures and clicks of claimed sessions")
        case .failed(let reason):
            activity.raise(
                Issue(
                    id: "eventTap", severity: .warning,
                    message: "Event tap not running (\(reason)) — scrolling may leak through claimed gestures",
                    fixHint: "Relaunch to finish enabling", fix: .relaunch))
        default:
            break
        }
        statusDirty = true
    }

    // MARK: Conflicts (docs/04 §9, docs/09 §4)

    /// Re-reads the built-in gestures and analyses the active config; logs every warning and
    /// error, and raises an issue when there are any.
    public func refreshConflicts() {
        guard let config = snapshot?.config else { return }
        systemGestures = options.systemGestures()
        conflicts = ConflictAnalyzer.analyze(config, systemGestures: systemGestures)
        let serious = conflicts.filter { $0.severity != .info }
        for conflict in serious { activity.write("CONFIG", "Conflict: \(conflict.description)") }
        if serious.isEmpty {
            activity.clear("config.conflicts")
        } else {
            let names = Set(serious.map(\.ruleName)).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
            activity.raise(
                Issue(
                    id: "config.conflicts", severity: .warning,
                    message: "\(serious.count) gesture conflict(s): \(names)",
                    fixHint: "run mtctl validate", fix: .openTrackpadSettings))
        }
    }

    /// Logs the Starter Pack rules that were written disabled (first launch).
    func logStarterDecisions() {
        for decision in starterDecisions {
            activity.write("CONFIG", "Starter Pack: \"\(decision.ruleName)\" written disabled — \(decision.reason)")
        }
        starterDecisions = []
    }

    // MARK: Debug simulation (docs/13 §9)

    /// Plays `frames` in real time through a second engine that runs the config at `configURL`
    /// in dry run, while the event tap also honors that engine's claim (``debugClaim``). Lets
    /// `scripts/e2e.sh` check suppression in the running app without touching the trackpad or
    /// the user's rules. The second engine follows this runtime's switches (enabled, paused,
    /// suspended) and its frontmost app unless `frontmost` overrides it, so a paused app fires
    /// nothing. Returns a summary. The app exposes it only in Debug builds.
    public func runDebugSimulation(
        frames: [TouchFrame], configURL: URL, traits: DeviceTraits, frontmost app: String? = nil
    ) async -> String {
        let shadow = MagicTouchRuntime(
            options: Options(
                configURL: configURL, source: .manual, execute: false,
                frontmostOverride: app ?? frontmost.bundleID, emitsEngineOutputs: true, claimCell: debugClaim))
        shadow.isEnabled = isEnabled
        shadow.pausedUntil = pausedUntil
        shadow.suspensions = suspensions
        await shadow.start()
        guard shadow.snapshot != nil else {
            let summary = "failed: \(shadow.configError?.description ?? "could not load \(configURL.path)")"
            setDebugSimulation(summary)
            return summary
        }
        await shadow.setDeviceTraits([1: traits])
        var fired: [String] = []
        shadow.onEvent = { [weak self] event in
            switch event {
            case .engine(.diagnostic(let diagnostic)):
                if case .claimed = diagnostic.kind, self?.debugSimulation == "running" {
                    self?.setDebugSimulation("claimed")
                }
            case .triggered(let record):
                fired.append(record.ruleName)
            default:
                break
            }
        }
        setDebugSimulation("running")
        var state = isEnabled ? (isPaused ? ", paused" : "") : ", disabled"
        if !suspensions.isEmpty { state += ", suspended" }
        activity.write(
            "DEBUG",
            "Simulating \(frames.count) frames with \(configURL.lastPathComponent) (dry run, frontmost "
                + "\(shadow.frontmost.bundleID ?? "unknown")\(state))")
        await shadow.play(frames, drain: 0.3, speed: 1)
        shadow.stop()
        debugClaim.store(.none)
        let summary =
            "finished: \(fired.count) event(s)"
            + (fired.isEmpty ? "" : " (\(Set(fired).sorted().joined(separator: ", ")))")
        setDebugSimulation(summary)
        activity.write("DEBUG", "Simulation \(summary)")
        return summary
    }

    private func setDebugSimulation(_ state: String) {
        debugSimulation = state
        writeStatusNow()
    }
}
