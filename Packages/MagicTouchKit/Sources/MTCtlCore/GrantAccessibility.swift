import AppKit
import ApplicationServices
import MagicTouchRuntime
import SystemIntegration

/// `mtctl doctor --fix` (`make grant`): walks the user through granting Accessibility, as far as
/// macOS allows. A permission cannot be granted programmatically, so it:
///
/// 1. asks for the terminal's own grant with the system prompt, if it is missing;
/// 2. launches the Magic Touch app (or asks the running one through
///    `magictouch://request-accessibility`) so it shows its own system prompt and appears in the list;
/// 3. opens System Settings ▸ Privacy & Security ▸ Accessibility;
/// 4. reveals `Magic Touch.app` in Finder, so it can be dragged into the list;
/// 5. polls the app's status file until the grant shows up, or 3 minutes pass.
enum GrantAccessibility {
    static let bundleID = "com.magictouch.app"
    static let settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    @MainActor
    static func run(_ parsed: ParsedArguments) async throws(CommandFailure) -> ExitCode {
        let timeout =
            try parsed.value("timeout").map { (text: String) throws(CommandFailure) in
                try ParsedArguments.duration(text)
            } ?? 180
        if !AXIsProcessTrusted() {
            let terminal = TerminalApp.name ?? "your terminal app"
            print("✘ Accessibility is missing for \(terminal) (mtctl --execute and watch-events need it)")
            print("  → showing the system prompt for \(terminal)")
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if appIsTrusted() {
            print("✔ Accessibility granted (Magic Touch app)")
            return .success
        }
        guard let appURL = appURL(parsed.value("app")) else {
            throw CommandFailure("Magic Touch.app not found; build it with make build, or pass --app PATH")
        }
        print("✘ Accessibility is missing for Magic Touch (\(appURL.path))")
        if let signing = CodeSigningInfo.read(at: appURL), signing.isAdHoc {
            print("  ⚠ this build is signed ad hoc, so the grant is lost on every rebuild — run make dev-cert first")
        }
        print("  If an old \"Magic Touch\" entry is in the list, remove it (−) first: it belongs to another build.")
        await requestPrompt(appURL: appURL)
        print("  → opened System Settings ▸ Privacy & Security ▸ Accessibility")
        if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) }
        print("  → revealed Magic Touch.app in Finder: drag it into the list, or turn on the entry the prompt added")
        NSWorkspace.shared.activateFileViewerSelecting([appURL])
        print("  waiting for the grant (up to \(Int(timeout)) s)…")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(for: .seconds(1))
            if appIsTrusted() {
                print("✔ Accessibility granted")
                return .success
            }
        }
        throw CommandFailure(
            "timed out waiting for the grant. Turn on Magic Touch in System Settings ▸ Privacy & Security ▸ "
                + "Accessibility, then run mtctl doctor", code: .missingPermission)
    }

    /// Whether the running app reports the grant in its status file.
    @MainActor
    static func appIsTrusted() -> Bool {
        guard let status = try? RuntimeStatus.read(), status.isProcessAlive else { return false }
        return status.permissions["accessibility"] == "granted"
    }

    /// Launches the app, or asks the running one to show its prompt.
    @MainActor
    static func requestPrompt(appURL: URL) async {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        if running, let url = URL(string: "magictouch://request-accessibility") {
            print("  → asked the running app to show its Accessibility prompt")
            NSWorkspace.shared.open(url)
            return
        }
        print("  → launching Magic Touch; it shows the system Accessibility prompt")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--request-accessibility"]
        _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
    }

    /// The app bundle: `--app`, the running app, the Debug build in this checkout, or Launch Services.
    @MainActor
    static func appURL(_ path: String?) -> URL? {
        if let path { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.bundleURL {
            return running
        }
        let build = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appending(path: "build/DerivedData/Build/Products/Debug/Magic Touch.app")
        if FileManager.default.fileExists(atPath: build.path) { return build }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
}
