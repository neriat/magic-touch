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
    /// Whether the app is registered to launch at login.
    @MainActor public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Registers or unregisters the app.
    @MainActor public static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
