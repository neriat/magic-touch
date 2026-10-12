import Foundation
import ServiceManagement
import SystemIntegration
import Testing

/// How `SMAppService.Status` maps to the login item state the menu, status file and
/// `mtctl doctor` show (docs/09 §8).
@Suite("LoginItem")
struct LoginItemTests {
    static let installed = URL(fileURLWithPath: "/Applications/Magic Touch.app")

    @Test("enabled and requiresApproval pass through")
    func registered() {
        #expect(LoginItem.resolve(.enabled, bundleURL: Self.installed, isReadOnlyVolume: false) == .enabled)
        #expect(
            LoginItem.resolve(.requiresApproval, bundleURL: Self.installed, isReadOnlyVolume: false)
                == .requiresApproval)
    }

    @Test("notFound for an installed, never-registered app means off")
    func notFoundIsOff() {
        #expect(LoginItem.resolve(.notFound, bundleURL: Self.installed, isReadOnlyVolume: false) == .notRegistered)
        #expect(LoginItem.resolve(.notRegistered, bundleURL: Self.installed, isReadOnlyVolume: false) == .notRegistered)
    }

    @Test("notFound from a DMG or a translocated copy means unavailable")
    func notFoundIsUnavailable() {
        let dmg = URL(fileURLWithPath: "/Volumes/Magic Touch/Magic Touch.app")
        #expect(LoginItem.resolve(.notFound, bundleURL: dmg, isReadOnlyVolume: true) == .notFound)
        let translocated = URL(
            fileURLWithPath: "/private/var/folders/x/AppTranslocation/1234/d/Magic Touch.app")
        #expect(LoginItem.resolve(.notFound, bundleURL: translocated, isReadOnlyVolume: false) == .notFound)
    }

    @Test("an app on a writable volume never reads as unavailable")
    func realVolume() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
        #expect(LoginItem.resolve(.notFound, bundleURL: url) == .notRegistered)
    }
}
