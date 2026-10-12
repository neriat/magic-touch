import AppKit
import ApplicationServices
import IOKit.hid
import Observation
import os

/// The state of a permission.
public enum PermissionStatus: String, Sendable, Hashable, Codable {
    /// Granted.
    case granted
    /// Denied or not asked yet.
    case missing
    /// Not known (the check is unavailable).
    case unknown
}

/// Tracks the permissions Magic Touch needs (docs/09 §1).
///
/// Refreshes on app activation, every 5 s while something is missing, and on demand. Missing
/// permissions are issues, never blockers.
@MainActor
@Observable
public final class PermissionCenter {
    /// Accessibility: posting events, the event tap and window management.
    public private(set) var accessibility: PermissionStatus = .unknown
    /// Input Monitoring: the optional "ignore after typing" keyboard tap.
    public private(set) var inputMonitoring: PermissionStatus = .unknown

    /// Called after a refresh that changed something.
    @ObservationIgnored public var onChange: ((PermissionCenter) -> Void)?

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let logger = Logger(subsystem: "com.magictouch.app", category: "permissions")

    /// Creates the center and reads the current state.
    public init() {
        refresh()
    }

    /// Whether Accessibility is granted.
    public var isAccessibilityGranted: Bool { accessibility == .granted }

    /// Re-reads every permission.
    public func refresh() {
        let newAccessibility: PermissionStatus = AXIsProcessTrusted() ? .granted : .missing
        let newInputMonitoring: PermissionStatus =
            switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
            case kIOHIDAccessTypeGranted: .granted
            case kIOHIDAccessTypeDenied: .missing
            default: .unknown
            }
        let changed = newAccessibility != accessibility || newInputMonitoring != inputMonitoring
        accessibility = newAccessibility
        inputMonitoring = newInputMonitoring
        if changed {
            let summary = "Accessibility \(newAccessibility.rawValue), Input Monitoring \(newInputMonitoring.rawValue)"
            logger.info("\(summary, privacy: .public)")
            onChange?(self)
        }
        updatePolling()
    }

    /// Shows the system Accessibility prompt (once per launch at most; macOS shows it only while
    /// the app is not trusted).
    public func promptForAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary  // kAXTrustedCheckOptionPrompt
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    /// Refreshes whenever the app becomes active.
    public func observeActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Opens System Settings at the Accessibility list.
    public static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    /// Opens System Settings at the Input Monitoring list.
    public static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    /// Opens System Settings at the Trackpad pane.
    public static func openTrackpadSettings() {
        open("x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    private func updatePolling() {
        let missing = accessibility != .granted
        if missing && pollTask == nil {
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, !Task.isCancelled else { return }
                    self.refresh()
                }
            }
        } else if !missing {
            pollTask?.cancel()
            pollTask = nil
        }
    }
}
