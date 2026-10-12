import ActionKit
import AppKit
import ApplicationServices
import ConfigModel

/// `mtctl probe …`: small effect probes for `scripts/e2e.sh` (docs/13 §3). They use the
/// Accessibility API and `NSRunningApplication`, so the script needs no Automation permission
/// (no "control System Events" prompts).
///
/// - `probe window [--app BUNDLE_ID]`: the focused window's frame and the expected half and
///   maximized frames of its screen, as JSON.
/// - `probe frontmost`: the frontmost app's bundle ID.
/// - `probe running BUNDLE_ID`: exit 0 when the app runs, 1 otherwise.
/// - `probe quit BUNDLE_ID [--force]`: asks the app to quit and waits up to 5 s; with `--force`,
///   then terminates it (for apps the e2e script launched itself).
enum ProbeCommand {
    // swiftlint:disable cyclomatic_complexity
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        guard let what = arguments.first else { throw CommandFailure("probe needs window, frontmost, running or quit") }
        let parsed = try ParsedArguments.parse(
            Array(arguments.dropFirst()), flags: ["force"], options: ["app"], maxPositionals: 1)
        switch what {
        case "window":
            return try window(bundleID: parsed.value("app"))
        case "frontmost":
            print(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
            return .success
        case "running":
            guard let bundleID = parsed.positionals.first else {
                throw CommandFailure("probe running needs a bundle ID")
            }
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
                ? .commandError : .success
        case "quit":
            guard let bundleID = parsed.positionals.first else { throw CommandFailure("probe quit needs a bundle ID") }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            for app in apps { app.terminate() }
            for _ in 0..<50 where !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if parsed.has("force") {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                    app.forceTerminate()
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            let stillRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
            print(stillRunning ? "\(bundleID) still running" : "\(bundleID) quit")
            return stillRunning ? .commandError : .success
        default:
            throw CommandFailure("unknown probe \"\(what)\"")
        }
    }
    // swiftlint:enable cyclomatic_complexity

    @MainActor
    private static func window(bundleID: String?) throws(CommandFailure) -> ExitCode {
        guard AXIsProcessTrusted() else {
            throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission)
        }
        let app =
            bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            ?? NSWorkspace.shared.frontmostApplication
        guard let app else { throw CommandFailure("no such app") }
        let frame: CGRect
        do {
            frame = try AXWindowManager.frame(of: try AXWindowManager.focusedWindow(pid: app.processIdentifier))
        } catch {
            throw CommandFailure("\(error)")
        }
        let screen = AXWindowManager.screen(containing: frame)
        func array(_ rect: CGRect?) -> [Int] {
            guard let rect else { return [] }
            return [
                Int(rect.minX.rounded()), Int(rect.minY.rounded()), Int(rect.width.rounded()),
                Int(rect.height.rounded()),
            ]
        }
        func matches(_ command: WindowCommand) -> Bool {
            guard let target = AXWindowManager.target(command, current: frame, screen: screen) else { return false }
            // Apps may round sizes to their resize increments; allow a few points.
            return abs(target.minX - frame.minX) <= 4 && abs(target.minY - frame.minY) <= 4
                && abs(target.width - frame.width) <= 12 && abs(target.height - frame.height) <= 12
        }
        Console.json([
            "app": app.bundleIdentifier ?? "", "frame": array(frame),
            "visible": array(AXWindowManager.axRect(fromCocoa: screen.visibleFrame)),
            "leftHalf": matches(.leftHalf), "rightHalf": matches(.rightHalf), "maximize": matches(.maximize),
        ])
        return .success
    }
}
