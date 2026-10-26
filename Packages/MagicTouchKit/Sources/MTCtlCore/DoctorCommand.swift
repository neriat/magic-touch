import ActionKit
import AppKit
import ApplicationServices
import ConfigModel
import ConfigStore
import IOKit.hid
import MTSBridge
import MagicTouchRuntime
import Synchronization
import SystemIntegration
import TouchCore

/// One line of the doctor report.
struct DoctorCheck {
    /// How the line is marked.
    enum Status: String {
        case ok, warning, error, info

        var mark: String {
            switch self {
            case .ok: "✔"
            case .warning: "⚠"
            case .error: "✘"
            case .info: "ℹ"
            }
        }
    }

    var id: String
    var status: Status
    var title: String
    var detail: String
    var fix: String?
}

/// `mtctl doctor [--json] [--fix]` (docs/13 §2): a status report with a fix hint per line.
enum DoctorCommand {
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["json", "quick", "fix", "include-scripts"],
            options: ["config", "export", "app", "timeout", "log-hours"], maxPositionals: 0)
        if parsed.has("fix") { return try await GrantAccessibility.run(parsed) }
        var checks: [DoctorCheck] = []
        checks += DoctorChecks.system()
        let status = try? RuntimeStatus.read()
        checks += DoctorChecks.app(status)
        checks += DoctorChecks.permissions(status)
        checks += await DoctorChecks.touch(sample: !parsed.has("quick"))
        checks.append(DoctorChecks.systemGesturesNote)
        checks += DoctorChecks.config(configURL(parsed.value("config")))
        checks += DoctorChecks.misc(status)
        let config = configURL(parsed.value("config"))
        checks += DoctorChecks.profilesAndSystem(status, configURL: config)
        if let export = parsed.value("export") {
            let request = DiagnosticsExport.Request(
                path: export, configURL: config, includeScripts: parsed.has("include-scripts"),
                logHours: try DoctorChecks.logHours(parsed), json: parsed.has("json"))
            return try await DiagnosticsExport.run(request, checks: checks)
        }
        if parsed.has("json") {
            Console.json(jsonReport(checks, status: status))
        } else {
            for check in checks {
                print("\(check.status.mark) \(check.title): \(check.detail)")
                if let fix = check.fix, check.status != .ok { print("    fix: \(fix)") }
            }
        }
        if !AXIsProcessTrusted() { return .missingPermission }
        return checks.contains { $0.status == .error } ? .commandError : .success
    }

    /// The `--json` object: the checks, plus the app's state from its status file.
    @MainActor
    static func jsonReport(_ checks: [DoctorCheck], status: RuntimeStatus?) -> [String: Any] {
        var object: [String: Any] = [
            "checks": DiagnosticsExport.checksJSON(checks),
            "terminalAccessibility": AXIsProcessTrusted(),
            "terminalApp": TerminalApp.name ?? "",
        ]
        guard let status, status.isProcessAlive else { return object }
        object["suppression"] = [
            "leaked": status.suppression.leaked, "swallowed": status.suppression.swallowed,
            "scroll": status.suppression.scroll ?? 0, "momentum": status.suppression.momentum ?? 0,
            "gestures": status.suppression.gestures ?? 0, "clicks": status.suppression.clicks ?? 0,
        ]
        object["eventTap"] = ["state": status.eventTap.state, "reenabled": status.eventTap.reenabled ?? 0]
        var app: [String: Any] = ["pid": status.process.pid, "enabled": status.enabled, "paused": status.paused]
        if let until = status.pausedUntil, status.paused { app["pausedUntil"] = until.ISO8601Format() }
        app["loginItem"] = status.loginItem
        app["frontmost"] = status.frontmost
        app["profiles"] = status.profiles?.active
        app["disabledBy"] = status.profiles?.disabledBy
        app["suspended"] = status.suspended
        object["app"] = app
        return object
    }

}

/// The individual doctor checks.
enum DoctorChecks {
    static func system() -> [DoctorCheck] {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var architecture = utsname()
        uname(&architecture)
        let machine = withUnsafeBytes(of: &architecture.machine) {
            String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) ?? "arm64"
        }
        return [
            DoctorCheck(
                id: "macos", status: version.majorVersion >= 26 ? .ok : .error, title: "macOS",
                detail: "\(ProcessInfo.processInfo.operatingSystemVersionString) on \(machine)",
                fix: "Magic Touch needs macOS 26 or later on Apple silicon"),
            DoctorCheck(id: "mtctl", status: .info, title: "mtctl", detail: MTCtl.version),
        ]
    }

    /// The log window `--export` collects, in hours (default 2, docs/09 §10).
    static func logHours(_ parsed: ParsedArguments) throws(CommandFailure) -> Double {
        guard let text = parsed.value("log-hours") else { return 2 }
        guard let hours = Double(text), hours > 0, hours <= 48 else {
            throw CommandFailure("--log-hours must be a number of hours in 0…48")
        }
        return hours
    }

    @MainActor
    static func app(_ status: RuntimeStatus?) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.magictouch.app").first
        if let status, status.isProcessAlive {
            var state = status.enabled ? (status.paused ? "paused" : "enabled") : "disabled"
            if status.enabled, status.paused, let until = status.pausedUntil {
                state = "paused until \(until.formatted(date: .abbreviated, time: .shortened))"
            }
            if let suspended = status.suspended, !suspended.isEmpty {
                state += ", suspended (\(suspended.joined(separator: ", ")))"
            }
            if status.dryRun { state += ", dry run" }
            checks.append(
                DoctorCheck(
                    id: "app", status: status.enabled && !status.paused ? .ok : .warning, title: "Magic Touch app",
                    detail: "\(status.process.version) running (pid \(status.process.pid)), \(state); "
                        + "\(status.config.active) active rules",
                    fix: "turn it on from the menu bar"))
            for issue in status.issues {
                checks.append(
                    DoctorCheck(
                        id: "app.issue.\(issue.id)", status: issue.severity == .error ? .error : .warning,
                        title: "App issue", detail: issue.message, fix: issue.fixHint))
            }
        } else if let running {
            checks.append(
                DoctorCheck(
                    id: "app", status: .warning, title: "Magic Touch app",
                    detail: "running (pid \(running.processIdentifier)) but its status file is missing or stale",
                    fix: "update the app; status.json arrives with M3"))
        } else {
            checks.append(
                DoctorCheck(
                    id: "app", status: .warning, title: "Magic Touch app", detail: "not running",
                    fix: "make run (or open Magic Touch.app)"))
        }
        // Signing of the running (or installed) app.
        let signing: CodeSigningInfo? =
            if let status, status.isProcessAlive { status.process.signing } else {
                (running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.magictouch.app"))
                    .flatMap { CodeSigningInfo.read(at: $0) }
            }
        if let signing {
            checks.append(
                DoctorCheck(
                    id: "app.signing", status: signing.isAdHoc ? .warning : .ok, title: "App signature",
                    detail: signing.isAdHoc
                        ? "ad hoc — Accessibility will reset on every rebuild" : "signed by \(signing.summary)",
                    fix: "run make dev-cert, then rebuild (docs/09 §1.2)"))
        }
        return checks
    }

    @MainActor
    static func permissions(_ status: RuntimeStatus?) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        let terminal = TerminalApp.name ?? "the terminal"
        checks.append(
            AXIsProcessTrusted()
                ? DoctorCheck(
                    id: "terminal.accessibility", status: .ok, title: "Accessibility (\(terminal))",
                    detail: "granted — mtctl --execute and watch-events can post and watch events")
                : DoctorCheck(
                    id: "terminal.accessibility", status: .error, title: "Accessibility (\(terminal))",
                    detail: TerminalApp.accessibilityHint(),
                    fix: "System Settings ▸ Privacy & Security ▸ Accessibility ▸ enable \(terminal)"))
        if let status, status.isProcessAlive {
            let granted = status.permissions["accessibility"] == "granted"
            checks.append(
                DoctorCheck(
                    id: "app.accessibility", status: granted ? .ok : .error, title: "Accessibility (Magic Touch app)",
                    detail: granted ? "granted" : "not granted — the app's actions that post events are skipped",
                    fix: "System Settings ▸ Privacy & Security ▸ Accessibility ▸ enable Magic Touch "
                        + "(after a rebuild with an ad-hoc signature, remove and re-add it)"))
        } else {
            checks.append(
                DoctorCheck(
                    id: "app.accessibility", status: .info, title: "Accessibility (Magic Touch app)",
                    detail: "unknown — the app is not running"))
        }
        let input = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        checks.append(
            DoctorCheck(
                id: "inputMonitoring", status: input == kIOHIDAccessTypeGranted ? .ok : .info,
                title: "Input Monitoring (\(terminal))",
                detail: input == kIOHIDAccessTypeGranted
                    ? "granted" : "not granted (only the app needs it, for ignore-after-typing)"
            ))
        return checks
    }

    @MainActor
    static func touch(sample: Bool) async -> [DoctorCheck] {
        let bridge = MultitouchBridge.shared
        do {
            try bridge.load()
        } catch {
            return [
                DoctorCheck(
                    id: "touch", status: .error, title: "MultitouchSupport", detail: "\(error)",
                    fix: "touch input is unavailable on this macOS version; please file an issue")
            ]
        }
        var checks = [
            DoctorCheck(
                id: "touch", status: .ok, title: "MultitouchSupport",
                detail: "loaded, MTTouch \(MTSBridgeModule.mtTouchSize) bytes "
                    + "(layout v\(MTSBridgeModule.headerLayoutVersion))"
            )
        ]
        let devices = bridge.devices()
        if devices.isEmpty {
            checks.append(
                DoctorCheck(
                    id: "devices", status: .warning, title: "Devices", detail: "no multitouch device found",
                    fix: "connect a Magic Trackpad"))
            return checks
        }
        var counts: [UInt64: Int] = [:]
        if sample {
            let sink = CountingSink()
            // Register only (a device is started at most once per process and never stopped;
            // docs/03 §5.1).
            for device in devices { bridge.attach(device, sink: sink) }
            try? await Task.sleep(for: .seconds(2))
            bridge.detachAll()
            counts = sink.counts.withLock { $0 }
        }
        for device in devices {
            let size = device.surfaceSizeMM.map { String(format: "%.0f×%.0f mm", $0.x, $0.y) } ?? "size unknown"
            let frames = counts[device.id] ?? 0
            let fps =
                sample
                ? (frames > 0
                    ? String(format: ", %.0f fps", Double(frames) / 2)
                    : ", idle (touch it during doctor to measure fps)") : ""
            checks.append(
                DoctorCheck(
                    id: "device.\(device.id)", status: .ok, title: "Device \(device.id)",
                    detail: "\(device.isBuiltIn ? "built-in trackpad" : "external trackpad"), \(size)\(fps)"))
        }
        return checks
    }

    /// Explains the pre-1.0.1 device bug (docs/03 §5.1), so a user whose trackpad lost its
    /// system gestures knows the cause and the cure.
    static let systemGesturesNote = DoctorCheck(
        id: "touch.systemGestures", status: .info, title: "System trackpad gestures",
        detail: "Magic Touch only registers a frame callback and never stops a trackpad. If system gestures "
            + "(Mission Control, Spaces, pinch zoom…) stopped working on a trackpad while pointing and "
            + "scrolling still work, an older build (before 1.0.1, including mtctl and test runs) could have "
            + "caused it by stopping the device; restart the Mac (or sleep and wake it) to restore them.")

    static func config(_ url: URL) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [
                DoctorCheck(
                    id: "config", status: .warning, title: "Config", detail: "\(url.path) does not exist",
                    fix: "launch the app once, or run mtctl init")
            ]
        }
        do {
            let check = try ConfigCheck.run(url: url)
            if let fatal = check.fatal {
                checks.append(
                    DoctorCheck(
                        id: "config", status: .error, title: "Config", detail: "\(url.path): \(fatal.description)",
                        fix: "mtctl validate shows the details"))
            } else if let loaded = check.loaded {
                let enabled = loaded.config.rules.filter(\.enabled).count
                let summary =
                    "\(url.path): \(loaded.totalRules) rules, \(enabled) enabled, \(check.errorCount) errors, "
                    + "\(check.warningCount) warnings"
                checks.append(
                    DoctorCheck(
                        id: "config", status: check.errorCount > 0 ? .error : (check.warningCount > 0 ? .warning : .ok),
                        title: "Config", detail: summary, fix: "mtctl validate shows the details"))
                checks += conflicts(loaded)
                checks += clickGestures(loaded.config, status: try? RuntimeStatus.read())
            }
        } catch {
            checks.append(DoctorCheck(id: "config", status: .error, title: "Config", detail: error.description))
        }
        let log = ActivityLog.defaultURL
        let size = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? nil
        checks.append(
            DoctorCheck(
                id: "log", status: .info, title: "Log",
                detail: size.map { "\(log.path) (\($0 / 1024) KB)" } ?? "\(log.path) (not created yet)"))
        return checks
    }

    static func misc(_ status: RuntimeStatus?) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        checks.append(
            SecureInputState.isEnabled
                ? DoctorCheck(
                    id: "secureInput", status: .warning, title: "Secure Input",
                    detail: "on — a password field has focus, so keyboard actions are skipped",
                    fix: "leave the password field (or quit the app holding Secure Input)")
                : DoctorCheck(id: "secureInput", status: .ok, title: "Secure Input", detail: "off"))
        checks += eventTap(status)
        checks.append(
            DoctorCheck(
                id: "dockBridge", status: DockBridge.isAvailable ? .ok : .warning, title: "Dock bridge",
                detail: DockBridge.isAvailable
                    ? "CoreDockSendNotification available (Mission Control, App Exposé, Show Desktop)"
                    : "CoreDockSendNotification missing — fallbacks (keys, Mission Control.app) are used"))
        let left = SymbolicHotKeys.isEnabled(SymbolicHotKeys.moveLeftSpace)
        let right = SymbolicHotKeys.isEnabled(SymbolicHotKeys.moveRightSpace)
        let spaces = left != false && right != false
        checks.append(
            DoctorCheck(
                id: "spaceShortcuts", status: spaces ? .ok : .warning, title: "Space shortcuts",
                detail: spaces
                    ? "⌃← / ⌃→ enabled" : "\"Move left/right a space\" is off — nextSpace/previousSpace won't work",
                fix: "System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Mission Control"))
        return checks
    }
}

/// Counts frames per device for the doctor's fps sample.
private final class CountingSink: FrameSink {
    let counts = Mutex<[UInt64: Int]>([:])

    func receive(_ frame: TouchFrame) {
        counts.withLock { $0[frame.deviceID, default: 0] += 1 }
    }
}
