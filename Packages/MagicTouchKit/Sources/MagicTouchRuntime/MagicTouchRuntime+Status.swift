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
    // MARK: Status file

    func startStatusWriter() {
        statusTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let counters = self.suppressor?.counters, counters != self.lastCounters {
                    self.lastCounters = counters
                    self.statusDirty = true
                }
                self.checkWatchdog()
                if self.statusDirty { self.writeStatusNow() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The current status, as written to the status file.
    public func currentStatus() -> RuntimeStatus {
        let bundle = Bundle.main
        let version = options.appVersion
        let devices = (touchSource?.devices ?? []).map {
            RuntimeStatus.Device(id: $0.id, name: $0.name, builtIn: $0.isBuiltIn, running: $0.isRunning)
        }
        let touch: String =
            switch touchSource?.status {
            case .running: "running"
            case .noDevices: "noDevices"
            case .unavailable(let reason): "unavailable: \(reason)"
            case .stopped: "stopped"
            case nil: "simulated"
            }
        let loaded = snapshot?.loaded
        return RuntimeStatus(
            version: RuntimeStatus.formatVersion, updatedAt: Date(),
            process: RuntimeStatus.Process(
                pid: ProcessInfo.processInfo.processIdentifier, version: version, bundlePath: bundle.bundlePath,
                signing: CodeSigningInfo.read(at: bundle.bundleURL), startedAt: startedAt,
                debugBuild: Self.isDebugBuild),
            enabled: isEnabled, pausedUntil: pausedUntil, paused: isPaused, dryRun: isDryRun,
            permissions: [
                "accessibility": permissions.accessibility.rawValue,
                "inputMonitoring": permissions.inputMonitoring.rawValue,
            ],
            touch: touch, devices: devices,
            config: RuntimeStatus.Config(
                path: options.configURL.path, rules: loaded?.totalRules ?? 0, active: ruleSet.rules.count,
                skipped: (loaded?.skippedRules.count ?? 0) + ruleSet.invalid.count, error: configError?.description,
                loadedAt: snapshot?.loadedAt),
            issues: activity.issues, eventTap: eventTapStatus(),
            suppression: suppressionStatus(),
            recentTriggers: Array(activity.recent.prefix(20)),
            frontmost: frontmost.bundleID,
            profiles: RuntimeStatus.Profiles(profileActivity),
            loginItem: options.loginItemState?().rawValue,
            suspended: suspensions.isEmpty ? nil : suspensions.map(\.rawValue).sorted(),
            typing: typingStatus(), tapToClick: tapToClick,
            watchdog: deviceManager == nil ? nil : RuntimeStatus.Watchdog(restarts: watchdogRestarts))
    }

    func typingStatus() -> RuntimeStatus.Typing? {
        let window = snapshot?.config.settings.ignoreAfterTypingMs ?? 0
        guard keyMonitor != nil || window > 0 else { return nil }
        return RuntimeStatus.Typing(ignoreAfterMs: window, tap: keyMonitor?.state.description ?? "off")
    }

    func eventTapStatus() -> RuntimeStatus.EventTap {
        guard let suppressor else {
            return RuntimeStatus.EventTap(state: "off (mtctl and tests run without the tap)")
        }
        let counters = suppressor.counters
        return RuntimeStatus.EventTap(
            state: suppressor.state.description, reenabled: counters.reenabled, debugSimulation: debugSimulation)
    }

    func suppressionStatus() -> RuntimeStatus.Suppression {
        let counters = suppressor?.counters ?? EventSuppressor.Counters()
        return RuntimeStatus.Suppression(
            leaked: counters.leaked, swallowed: counters.swallowed, scroll: counters.scroll,
            momentum: counters.momentum, gestures: counters.gestures, clicks: counters.clicks)
    }

    func writeStatusNow() {
        guard let url = options.statusFileURL else { return }
        statusDirty = false
        do {
            try ConfigStore.atomicWrite(try currentStatus().encoded(), to: url)
        } catch {
            logger.error("Could not write the status file: \(String(describing: error), privacy: .public)")
        }
    }
}

extension MagicTouchRuntime {
    /// Whether this is a Debug build.
    nonisolated static var isDebugBuild: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }
}
