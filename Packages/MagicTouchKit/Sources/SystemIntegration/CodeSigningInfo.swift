import Foundation
import Security
import ServiceManagement

/// How a bundle or binary is signed (docs/09 §1.2). `mtctl doctor` warns about ad-hoc builds,
/// because macOS forgets their Accessibility grant on every rebuild.
public struct CodeSigningInfo: Sendable, Hashable, Codable {
    /// The signing identifier, such as `com.magictouch.app`.
    public var identifier: String?
    /// Whether the signature is ad hoc (no certificate).
    public var isAdHoc: Bool
    /// The leaf certificate's name, such as "Magic Touch Dev" or "Apple Development: …".
    public var authority: String?
    /// The team ID, if any.
    public var teamID: String?

    /// A short description such as "Magic Touch Dev" or "ad hoc".
    public var summary: String {
        if isAdHoc { return "ad hoc" }
        return authority ?? teamID ?? "signed"
    }

    /// Reads the signature of the code at `url` (an app bundle or a binary), or `nil` when it is
    /// unsigned or unreadable.
    public static func read(at url: URL) -> CodeSigningInfo? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
            let info = information as? [String: Any]
        else { return nil }
        let codeFlags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let certificates = (info[kSecCodeInfoCertificates as String] as? [SecCertificate]) ?? []
        let authority = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let adHoc = codeFlags & SecCodeSignatureFlags.adhoc.rawValue != 0 || certificates.isEmpty
        return CodeSigningInfo(
            identifier: info[kSecCodeInfoIdentifier as String] as? String, isAdHoc: adHoc, authority: authority,
            teamID: info[kSecCodeInfoTeamIdentifier as String] as? String)
    }
}

/// Launch at login through `SMAppService.mainApp` (docs/09 §8).
public enum LoginItem {
    /// The login item's state.
    public enum State: String, Sendable, Codable {
        /// Registered and allowed.
        case enabled
        /// Registered, but the user must approve it in System Settings ▸ General ▸ Login Items.
        case requiresApproval
        /// Not registered: Launch at Login is off.
        case notRegistered
        /// Genuinely unavailable: the app runs from a disk image or an App Translocation copy,
        /// which macOS can't register as a login item.
        case notFound

        /// A phrase for the menu, the log and `mtctl doctor`.
        public var summary: String {
            switch self {
            case .enabled: "on"
            case .requiresApproval: "waiting for approval in System Settings ▸ General ▸ Login Items"
            case .notRegistered: "off"
            case .notFound: "unavailable (the app runs from a disk image or a translocated copy)"
            }
        }
    }

    /// The current state of the running app's login item.
    @MainActor public static var state: State {
        resolve(SMAppService.mainApp.status, bundleURL: Bundle.main.bundleURL)
    }

    /// Maps an `SMAppService.Status` to a ``State``.
    ///
    /// `SMAppService.mainApp` reports `.notFound` for an app that was simply never registered
    /// (Background Task Management has no record of it yet), so `.notFound` means "off" unless
    /// the bundle sits where macOS can't register it: a read-only volume (the mounted DMG) or an
    /// App Translocation copy. `isReadOnlyVolume` overrides the volume lookup (for tests).
    public static func resolve(_ status: SMAppService.Status, bundleURL: URL, isReadOnlyVolume: Bool? = nil) -> State {
        switch status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound:
            return isUnregistrable(bundleURL, isReadOnlyVolume: isReadOnlyVolume) ? .notFound : .notRegistered
        default: return .notRegistered
        }
    }

    /// Whether macOS can't register the bundle at `url` as a login item.
    static func isUnregistrable(_ url: URL, isReadOnlyVolume: Bool?) -> Bool {
        if url.path.contains("/AppTranslocation/") { return true }
        if let isReadOnlyVolume { return isReadOnlyVolume }
        return (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
    }

    /// Whether the app is registered to launch at login (approved or waiting for approval).
    @MainActor public static var isEnabled: Bool { state == .enabled || state == .requiresApproval }

    /// Opens System Settings ▸ General ▸ Login Items.
    @MainActor public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Registers or unregisters the app.
    @MainActor public static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
