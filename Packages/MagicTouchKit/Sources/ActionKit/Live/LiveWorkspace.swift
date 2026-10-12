import AppKit
import Carbon.HIToolbox

/// Opens apps, URLs and files with `NSWorkspace` (docs/05 §2.6).
@MainActor
public final class LiveWorkspace: WorkspaceService {
    /// Creates the service.
    public init() {}

    /// Launches the app, or hides it when `toggle` is set and it is frontmost.
    public func openApp(_ bundleID: String, toggle: Bool) async throws -> String {
        if toggle, let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID {
            front.hide()
            return "hid \(bundleID)"
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw ActionError("no app with bundle ID \(bundleID) is installed")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return "launched \(bundleID) (pid \(app.processIdentifier))"
    }

    /// Opens a URL with its default handler.
    public func open(_ url: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open(url, configuration: configuration)
    }

    /// Opens a file or folder, optionally with a given app.
    public func openFile(_ path: String, withApp bundleID: String?) async throws {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard FileManager.default.fileExists(atPath: expanded) else { throw ActionError("\(expanded) does not exist") }
        let configuration = NSWorkspace.OpenConfiguration()
        if let bundleID {
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                throw ActionError("no app with bundle ID \(bundleID) is installed")
            }
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
        }
    }

    /// The frontmost app's bundle ID.
    public func frontmostBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Whether an app with this bundle ID is installed.
    public func appExists(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// Whether an app is installed, callable from any thread (for config validation).
    public nonisolated static func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}

/// Reads Accessibility trust and Secure Input from the system.
@MainActor
public final class LivePermissions: PermissionReading {
    /// Creates the reader.
    public init() {}

    /// `AXIsProcessTrusted()`.
    public var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    /// `IsSecureEventInputEnabled()`.
    public var isSecureInputEnabled: Bool { SecureInputState.isEnabled }
}

/// Secure Input (docs/09 §5).
public enum SecureInputState {
    /// Whether a password field (or another app) has turned Secure Input on.
    public static var isEnabled: Bool { IsSecureEventInputEnabled() }
}
