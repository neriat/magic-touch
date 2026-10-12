import AppKit
import Combine
import Foundation
import Observation
import Sparkle

/// Sparkle 2 updates (docs/10 §6). The feed is `SUFeedURL` in Info.plist and the EdDSA public
/// key is `SUPublicEDKey`, filled from the `MT_SPARKLE_PUBLIC_KEY` build setting.
///
/// The updater only starts when the build carries a valid public key. Local builds (no key)
/// keep "Check for Updates…" clickable but explain that updates are off for this copy.
/// Automatic checks follow `SUEnableAutomaticChecks` (on by default; Sparkle's own defaults
/// key), and system profiling is off (`SUEnableSystemProfiling` is false).
@MainActor
@Observable
final class Updater {
    /// Whether the build has a usable EdDSA public key, so the updater runs.
    let isConfigured: Bool
    /// Whether Sparkle can start a check right now (false while one is running).
    private(set) var canCheckForUpdates = false
    /// Whether Sparkle checks for updates on its own (Settings ▸ General; Sparkle's own default).
    var checksAutomatically: Bool {
        didSet {
            guard checksAutomatically != oldValue else { return }
            controller?.updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: AnyCancellable?

    /// Creates the updater. `enabled` is false for UI tests.
    init(enabled: Bool, bundle: Bundle = .main) {
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        isConfigured = enabled && Self.isValidPublicKey(key)
        guard isConfigured else {
            controller = nil
            checksAutomatically = false
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.startUpdater()
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        observation = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
    }

    /// "Check for Updates…": Sparkle's standard check, or an explanation in builds without a key.
    func checkForUpdates() {
        if let controller {
            NSApp.activate()
            controller.checkForUpdates(nil)
            return
        }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Updates are off for this copy")
        alert.informativeText = String(
            localized: """
                This is a local build without an update signing key. Release builds from GitHub update \
                themselves; to update a local build, run `make install` again.
                """)
        alert.runModal()
    }

    /// Whether `key` is a base64 Ed25519 public key (32 bytes).
    nonisolated static func isValidPublicKey(_ key: String) -> Bool {
        guard let data = Data(base64Encoded: key.trimmingCharacters(in: .whitespaces)) else { return false }
        return data.count == 32
    }
}
