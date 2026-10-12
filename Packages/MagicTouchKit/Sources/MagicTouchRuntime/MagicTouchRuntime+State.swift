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
    // MARK: Context and state

    func pushContext() {
        Task { await pushContextNow() }
    }

    func pushContextNow() async {
        var context = EngineContext(
            frontmostBundleID: frontmost.bundleID, enabled: isEnabled, paused: isPaused || !suspensions.isEmpty,
            dryRun: isDryRun, tapToClick: tapToClick)
        if let touchSource {
            for device in touchSource.devices { context.devices[device.id] = DeviceTraits(device) }
        }
        for (id, traits) in manualDeviceTraits { context.devices[id] = traits }
        await engine.update(context: context)
    }

    func stateChanged() {
        issues = activity.issues
        recentTriggers = Array(activity.recent.prefix(20))
        statusDirty = true
        pushContext()
        onEvent?(.stateChanged)
    }

    func permissionsChanged() {
        if started { startSuppressorIfPossible() }
        guard options.reportsPermissionIssues else { return }
        if permissions.isAccessibilityGranted {
            if activity.clear("permission.accessibility") { activity.write("STATE", "Accessibility granted") }
        } else {
            activity.raise(
                Issue(
                    id: "permission.accessibility", severity: .error,
                    message: "Accessibility not granted — actions that post events are skipped",
                    fixHint: "System Settings ▸ Privacy & Security ▸ Accessibility", fix: .openAccessibilitySettings))
        }
        stateChanged()
    }

    func observeTouchSource() {
        guard let touchSource else { return }
        withObservationTracking {
            _ = touchSource.devices
            _ = touchSource.status
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.touchSourceChanged()
                self.observeTouchSource()
            }
        }
        touchSourceChanged()
    }

    func touchSourceChanged() {
        guard let touchSource else { return }
        let names = touchSource.devices.map { "\($0.name)\($0.isRunning ? "" : " (not listening)")" }
        if let previous = lastDeviceNames, previous != names {
            activity.write("STATE", "Devices: \(names.isEmpty ? "none" : names.joined(separator: ", "))")
        }
        lastDeviceNames = names
        if case .unavailable(let reason) = touchSource.status {
            activity.raise(
                Issue(
                    id: "touch.unavailable", severity: .error, message: "Touch input unavailable: \(reason)",
                    fixHint: "run mtctl doctor", fix: .openLog))
        } else {
            activity.clear("touch.unavailable")
        }
        stateChanged()
    }

    func restoreState() {
        guard let store = options.stateStore else { return }
        if store.object(forKey: StateKey.enabled) != nil { isEnabled = store.bool(forKey: StateKey.enabled) }
        menuDryRun = store.bool(forKey: StateKey.dryRun)
        if let date = store.object(forKey: StateKey.pausedUntil) as? Date, date > Date() {
            pausedUntil = date
            schedulePauseEnd()
        }
    }

    /// Whether the system's tap to click is on, from the built-in gestures read with the config
    /// (docs/09 §4). Unknown (no list) counts as on, so clicks stay suppressed.
    var tapToClick: Bool {
        systemGestures.first { $0.id == "Clicking" }?.enabled ?? true
    }

    func schedulePauseEnd() {
        pauseTask?.cancel()
        guard let pausedUntil else { return }
        pauseTask = Task { [weak self] in
            let seconds = pausedUntil.timeIntervalSinceNow
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            self?.pause(until: nil)
        }
    }

    func logStartup() {
        let rules = snapshot?.loaded.totalRules ?? 0
        let devices = touchSource?.devices.map { $0.isBuiltIn ? "built-in" : "external" } ?? []
        let deviceText =
            touchSource == nil
            ? "simulated" : devices.isEmpty ? "none yet" : "\(devices.count) (\(devices.joined(separator: ", ")))"
        let mode = options.execute ? "" : ", dry run"
        activity.write(
            "START",
            "Magic Touch \(options.appVersion): config \(options.configURL.path) (\(rules) rules), "
                + "devices \(deviceText), Accessibility \(permissions.accessibility.rawValue)\(mode)")
    }
}
