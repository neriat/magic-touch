import AppKit
import Observation

/// Tracks the frontmost app's bundle ID (docs/09 §7). Per-app profiles use it from M5; `mtctl
/// simulate --frontmost` overrides it.
@MainActor
@Observable
public final class FrontmostAppObserver {
    /// The frontmost app's bundle ID (or the override).
    public private(set) var bundleID: String?
    /// When set, ``bundleID`` always returns this value.
    public let override: String?

    /// Called when the frontmost app changes.
    @ObservationIgnored public var onChange: ((String?) -> Void)?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    /// Creates the observer. With `override`, the system is never asked.
    public init(override: String? = nil) {
        self.override = override
        bundleID = override ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Starts following app activations.
    public func start() {
        guard override == nil, observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, self.bundleID != bundleID else { return }
                self.bundleID = bundleID
                self.onChange?(bundleID)
            }
        }
    }

    /// Stops following app activations.
    public func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }
}
