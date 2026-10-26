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
/// - `probe scroll [--count 5] [--dy 1] [--interval 50ms]`: posts tiny pixel scroll events that
///   carry ``MagicTouchTestMarker`` (not Magic Touch's marker), for the suppression test. Run it
///   only while `watch-events --swallow` is live, which drops them before any app.
/// - `probe click [--button left|right] [--hold 80ms]`: posts one mouse down/up pair at the
///   pointer with ``MagicTouchTestMarker``, so the app's event tap treats it like a physical
///   press (click gestures, docs/13 §12). Same rule: only under `watch-events --swallow`.
enum ProbeCommand {
    // swiftlint:disable cyclomatic_complexity
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        guard let what = arguments.first else {
            throw CommandFailure("probe needs window, frontmost, running, quit, scroll or click")
        }
        let parsed = try ParsedArguments.parse(
            Array(arguments.dropFirst()), flags: ["force"],
            options: ["app", "count", "dy", "interval", "button", "hold"], maxPositionals: 1)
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
        case "scroll":
            return try await scroll(parsed)
        case "click":
            return try await click(parsed)
        default:
            throw CommandFailure("unknown probe \"\(what)\"")
        }
    }

    /// Posts `count` pixel scroll events of `dy` with the test marker.
    @MainActor
    private static func scroll(_ parsed: ParsedArguments) async throws(CommandFailure) -> ExitCode {
        guard AXIsProcessTrusted() else {
            throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission)
        }
        let count = Int(parsed.value("count") ?? "5") ?? 5
        let delta = Int32(parsed.value("dy") ?? "1") ?? 1
        guard (1...50).contains(count), (-5...5).contains(delta) else {
            throw CommandFailure("--count must be 1–50 and --dy −5…5 (tiny scrolls only)")
        }
        let interval =
            try parsed.value("interval").map { (text: String) throws(CommandFailure) in
                try ParsedArguments.duration(text)
            } ?? 0.05
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw CommandFailure("could not create an event source")
        }
        source.userData = MagicTouchTestMarker
        for index in 0..<count {
            if index > 0 { try? await Task.sleep(for: .seconds(interval)) }
            CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)?
                .post(tap: .cghidEventTap)
        }
        print("posted \(count) test scroll event(s) dy=\(delta)")
        return .success
    }
    /// Posts one mouse down/up pair at the pointer with the test marker.
    @MainActor
    private static func click(_ parsed: ParsedArguments) async throws(CommandFailure) -> ExitCode {
        guard AXIsProcessTrusted() else {
            throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission)
        }
        let right: Bool
        switch parsed.value("button") ?? "left" {
        case "left": right = false
        case "right": right = true
        default: throw CommandFailure("--button must be left or right")
        }
        let hold =
            try parsed.value("hold").map { (text: String) throws(CommandFailure) in
                try ParsedArguments.duration(text)
            } ?? 0.08
        guard (0...2).contains(hold) else { throw CommandFailure("--hold must be at most 2 s") }
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw CommandFailure("could not create an event source")
        }
        source.userData = MagicTouchTestMarker
        let location = CGEvent(source: nil)?.location ?? .zero
        let button: CGMouseButton = right ? .right : .left
        let (downType, upType): (CGEventType, CGEventType) =
            right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        CGEvent(
            mouseEventSource: source, mouseType: downType, mouseCursorPosition: location, mouseButton: button)?
            .post(tap: .cghidEventTap)
        try? await Task.sleep(for: .seconds(hold))
        CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: location, mouseButton: button)?
            .post(tap: .cghidEventTap)
        print("posted a test \(right ? "right" : "left") click (held \(Int((hold * 1000).rounded())) ms)")
        return .success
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
