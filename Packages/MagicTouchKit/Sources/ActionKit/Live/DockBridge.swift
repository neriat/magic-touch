import CoreFoundation
import Darwin

/// The one place that calls the private Dock notification API (docs/05 §2.5).
///
/// `CoreDockSendNotification` is resolved at runtime with `dlsym` from ApplicationServices
/// (HIServices). When it is missing, callers use their fallback.
public enum DockBridge {
    private typealias SendNotification = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void

    private static let send: SendNotification? = {
        let path = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        guard let handle = dlopen(path, RTLD_LAZY), let symbol = dlsym(handle, "CoreDockSendNotification") else {
            return nil
        }
        return unsafeBitCast(symbol, to: SendNotification.self)
    }()

    /// Whether the private function resolved.
    public static var isAvailable: Bool { send != nil }

    /// Mission Control.
    public static let missionControl = "com.apple.expose.awake"
    /// App Exposé (the front app's windows).
    public static let appExpose = "com.apple.expose.front.awake"
    /// Show Desktop.
    public static let showDesktop = "com.apple.showdesktop.awake"

    /// Sends a Dock notification. Returns `false` when the function is unavailable.
    @discardableResult
    public static func post(_ notification: String) -> Bool {
        guard let send else { return false }
        send(notification as CFString, nil)
        return true
    }
}
