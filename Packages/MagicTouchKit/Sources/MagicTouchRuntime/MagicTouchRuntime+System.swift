import ConfigModel
import Foundation
import GestureEngine
import SystemIntegration
import TouchCore

/// Why the engine is held without the user pausing it (docs/09 §6).
public enum Suspension: String, Sendable, Hashable, Codable, CaseIterable {
    /// The system is asleep.
    case sleeping
    /// Another user's session is active (fast user switching).
    case userSwitched
    /// The screen is locked.
    case screenLocked

    var phrase: String {
        switch self {
        case .sleeping: "the system is asleep"
        case .userSwitched: "another user is active"
        case .screenLocked: "the screen is locked"
        }
    }
}

extension MagicTouchRuntime {
    // MARK: System events (docs/09 §6)

    /// Handles an OS event: sleep and wake, hot-plug, fast user switching and screen lock.
    /// Each is logged as a `STATE` line.
    public func handleSystemEvent(_ event: DeviceEventMonitor.Event) {
        switch event {
        case .devicesChanged:
            activity.write("STATE", "Trackpad connected or disconnected; re-enumerating devices")
            deviceManager?.devicesDidChange()
        case .willSleep:
            deviceManager?.systemWillSleep()
            suspend(.sleeping, detail: "device callbacks unregistered")
        case .didWake:
            deviceManager?.systemDidWake()
            resume(.sleeping, detail: "re-registering devices in 1 s")
            wakeCheckTask?.cancel()
            wakeCheckTask = Task { [weak self] in
                try? await Task.sleep(for: DeviceManager.wakeDelay + .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.verifyAfterWake()
            }
        case .sessionDidResignActive:
            suspend(.userSwitched, detail: "event tap stopped")
            suppressor?.stop()
        case .sessionDidBecomeActive:
            // Re-register the device callbacks (never stop/start them; docs/03 §5.1).
            deviceManager?.sessionDidResume()
            resume(.userSwitched, detail: deviceManager == nil ? "" : "re-registering devices in 1 s")
            startSuppressorIfPossible()
        case .screenLocked:
            suspend(.screenLocked, detail: "")
        case .screenUnlocked:
            deviceManager?.sessionDidResume()
            resume(.screenLocked, detail: deviceManager == nil ? "" : "re-registering devices in 1 s")
        }
    }

    /// Holds the engine for `reason`: drops the session in progress and clears claims.
    func suspend(_ reason: Suspension, detail: String) {
        guard !suspensions.contains(reason) else { return }
        suspensions.insert(reason)
        let engine = engine
        Task { await engine.reset() }
        activity.write("STATE", "Suspended: \(reason.phrase)" + (detail.isEmpty ? "" : "; \(detail)"))
        stateChanged()
    }

    /// Ends the hold for `reason`.
    func resume(_ reason: Suspension, detail: String) {
        guard suspensions.remove(reason) != nil else { return }
        let rest =
            suspensions.isEmpty
            ? "" : " (still suspended: \(suspensions.map(\.phrase).sorted().joined(separator: ", ")))"
        activity.write(
            "STATE", "Resumed: \(reason.phrase) no more" + (detail.isEmpty ? "" : "; \(detail)") + rest)
        stateChanged()
    }

    /// After wake: the devices were restarted and the event tap must still be enabled.
    func verifyAfterWake() {
        let devices = touchSource?.devices.filter(\.isRunning).map(\.name) ?? []
        var line = "After wake: \(devices.isEmpty ? "no device running" : devices.joined(separator: ", ") + " running")"
        if let suppressor {
            if suppressor.ensureEnabled() {
                line += "; event tap was disabled, re-enabled it"
            } else {
                line += "; event tap \(suppressor.state.description)"
            }
        }
        activity.write("STATE", line)
        statusDirty = true
    }

    // MARK: Device watchdog (docs/03 §5)

    /// Called every second by the status loop: when the event tap saw trackpad activity since the
    /// last check, lets the device manager re-register devices that stay silent (never stops them).
    func checkWatchdog() {
        guard let suppressor, let deviceManager, suspensions.isEmpty else { return }
        let activity = suppressor.lastTrackpadActivity
        guard WatchdogGate.isFresh(activity, lastChecked: lastWatchdogActivity, now: KeyActivityCell.uptimeNanos())
        else { return }
        lastWatchdogActivity = activity
        let restarted = deviceManager.noteTrackpadActivity()
        guard !restarted.isEmpty else { return }
        watchdogRestarts += restarted.count
        let names = restarted.map { id in
            touchSource?.devices.first { $0.id == id }?.name ?? "device \(id)"
        }
        self.activity.write(
            "STATE",
            "Watchdog: \(names.joined(separator: ", ")) sent no frames for 10 s while the trackpad was in use; "
                + "re-registered their callbacks")
        statusDirty = true
    }

    // MARK: Ignore after typing (docs/09 §5)

    /// Starts or stops the keyboard tap to match `settings.ignoreAfterTypingMs`. Raises an issue
    /// when the tap can't start (Input Monitoring).
    func updateKeyMonitor() {
        guard let keyMonitor else { return }
        let wanted = (snapshot?.config.settings.ignoreAfterTypingMs ?? 0) > 0
        if wanted && !keyMonitor.isRunning {
            let state = keyMonitor.start()
            if state == .running {
                activity.clear("permission.inputMonitoring")
                let window = snapshot?.config.settings.ignoreAfterTypingMs ?? 0
                activity.write("STATE", "Keyboard tap running: gestures are ignored for \(window) ms after typing")
            } else {
                activity.raise(
                    Issue(
                        id: "permission.inputMonitoring", severity: .warning,
                        message: "Ignore-after-typing is on, but the keyboard tap can't start (\(state.description))",
                        fixHint: "System Settings ▸ Privacy & Security ▸ Input Monitoring ▸ enable Magic Touch",
                        fix: .openInputMonitoringSettings))
            }
            statusDirty = true
        } else if !wanted && keyMonitor.isRunning {
            keyMonitor.stop()
            activity.write("STATE", "Keyboard tap stopped (ignoreAfterTypingMs is 0)")
            statusDirty = true
        }
        if !wanted { activity.clear("permission.inputMonitoring") }
    }

    // MARK: Profiles (docs/04 §8)

    /// The profiles that apply to the frontmost app.
    public var profileActivity: ProfileActivity {
        ruleSet.profileActivity(frontmost: frontmost.bundleID)
    }

    /// Logs the active profiles when they change (app switches that change nothing stay quiet).
    func logProfilesIfChanged() {
        let current = profileActivity
        let key = current.disabledBy.map { "off:\($0)" } ?? current.active.joined(separator: "|")
        guard key != lastProfileKey else { return }
        let first = lastProfileKey == nil
        lastProfileKey = key
        // Only one global profile and nothing app-specific: nothing worth logging at launch.
        if first && current.disabledBy == nil && ruleSet.profiles.count <= 1 { return }
        activity.write("STATE", "Profiles for \(current.app ?? "unknown app"): \(current.summary)")
    }
}

/// Whether the event tap's activity stamp is news for the watchdog: newer than the last one
/// handled, and at most two seconds old (the status loop runs every second).
enum WatchdogGate {
    static let freshness: UInt64 = 2_000_000_000

    static func isFresh(_ activity: UInt64, lastChecked: UInt64, now: UInt64) -> Bool {
        activity != 0 && activity > lastChecked && now >= activity && now - activity <= freshness
    }
}

extension KeyActivityCell {
    /// The current `CLOCK_UPTIME_RAW` time in nanoseconds.
    static func uptimeNanos() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }
}
