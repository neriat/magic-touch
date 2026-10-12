import AppKit
import ConfigStore
import GestureEngine
import MagicTouchRuntime
import SystemIntegration

/// The M5 doctor checks: per-app profiles, launch at login, suspensions, ignore-after-typing,
/// tap to click and the device watchdog.
extension DoctorChecks {
    @MainActor
    static func profilesAndSystem(_ status: RuntimeStatus?, configURL: URL = ConfigStore.defaultURL)
        -> [DoctorCheck]
    {
        var checks: [DoctorCheck] = []
        checks.append(profiles(status, configURL: configURL))
        guard let status, status.isProcessAlive else { return checks }
        if let loginItem = status.loginItem.flatMap(LoginItem.State.init(rawValue:)) {
            let mark: DoctorCheck.Status =
                switch loginItem {
                case .enabled: .ok
                case .notRegistered: .info
                case .requiresApproval, .notFound: .warning
                }
            checks.append(
                DoctorCheck(
                    id: "loginItem", status: mark, title: "Launch at login", detail: loginItem.summary,
                    fix: loginItemFix(loginItem)))
        }
        if let typing = status.typing {
            let running = typing.tap == "running"
            let detail =
                typing.ignoreAfterMs > 0
                ? "gestures are ignored for \(typing.ignoreAfterMs) ms after a key press; keyboard tap \(typing.tap)"
                : "off (settings.ignoreAfterTypingMs is 0)"
            checks.append(
                DoctorCheck(
                    id: "typing", status: typing.ignoreAfterMs > 0 && !running ? .warning : .info,
                    title: "Ignore after typing", detail: detail,
                    fix: typing.ignoreAfterMs > 0 && !running
                        ? "System Settings ▸ Privacy & Security ▸ Input Monitoring ▸ enable Magic Touch" : nil))
        }
        if let tapToClick = status.tapToClick {
            checks.append(
                DoctorCheck(
                    id: "tapToClick", status: .info, title: "Tap to click",
                    detail: tapToClick
                        ? "on — 1- and 2-finger tap rules also swallow the click the tap makes"
                        : "off — taps make no click, so tap rules don't suppress clicks"))
        }
        if let watchdog = status.watchdog {
            checks.append(
                DoctorCheck(
                    id: "watchdog", status: .info, title: "Device watchdog",
                    detail: watchdog.restarts == 0
                        ? "armed (re-registers a trackpad that sends no frames for 10 s while in use); none yet"
                        : "re-registered \(watchdog.restarts) device(s) since launch (see the log's STATE lines)"))
        }
        return checks
    }

    /// The profiles that apply to the frontmost app: from the running app, else resolved from
    /// the config for the frontmost app now.
    @MainActor
    static func profiles(_ status: RuntimeStatus?, configURL: URL) -> DoctorCheck {
        if let status, status.isProcessAlive, let profiles = status.profiles {
            let activity = ProfileActivity(
                app: status.frontmost, active: profiles.active, disabledBy: profiles.disabledBy)
            return DoctorCheck(
                id: "profiles", status: .info, title: "Profiles",
                detail: "frontmost \(status.frontmost ?? "unknown"): \(activity.summary)")
        }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let loaded = try? ConfigCheck.run(url: configURL).loaded else {
            return DoctorCheck(id: "profiles", status: .info, title: "Profiles", detail: "the config did not load")
        }
        let activity = CompiledRuleSet(config: loaded.config).profileActivity(frontmost: app)
        return DoctorCheck(
            id: "profiles", status: .info, title: "Profiles",
            detail: "frontmost \(app ?? "unknown"): \(activity.summary) (from the config)")
    }

    /// The doctor's hint for a login item state (shown for every state but `enabled`).
    static func loginItemFix(_ state: LoginItem.State) -> String? {
        switch state {
        case .enabled: nil
        case .requiresApproval: "System Settings ▸ General ▸ Login Items ▸ allow Magic Touch"
        case .notRegistered: "turn on Launch at Login in the Magic Touch menu if you want it"
        case .notFound: "move Magic Touch to /Applications and open it from there, then use the menu's Launch at Login"
        }
    }
}
