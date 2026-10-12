import AppKit
import ConfigModel
import ConfigStore
import KeyboardShortcuts
import MTCtlCore
import RuleEditing
import SwiftUI
import UniformTypeIdentifiers

extension KeyboardShortcuts.Name {
    /// The global shortcut that turns Magic Touch on or off (Settings ▸ General, docs/07 §6).
    static let toggleMagicTouch = Self("toggleMagicTouch")
}

/// Windows, onboarding and the Settings actions that are not config edits (docs/07 §6, §7, §9).
extension AppCoordinator {
    /// Links for the Help menu.
    enum HelpLink {
        static let docs = URL(string: "https://neriat.github.io/magic-touch/")
        static let releaseNotes = URL(string: "https://github.com/neriat/magic-touch/releases")
        static let newIssue = URL(string: "https://github.com/neriat/magic-touch/issues/new")
    }

    // MARK: Windows

    /// Opens a window scene ("main", "onboarding", "cheatsheet") and brings the app forward.
    func openWindow(_ id: String) {
        openWindowAction?(id: id)
        NSApp.activate()
    }

    /// Opens the main window at `pane` of Settings.
    func openSettings(_ pane: SettingsPane = .general) {
        editor.showSettings(pane)
        openWindow("main")
    }

    /// Opens the main window at the Profiles screen.
    func openProfiles() {
        editor.showProfiles(selecting: nil)
        openWindow("main")
    }

    /// Whether the menu-bar icon shows (`settings.showMenuBarIcon`).
    var showsMenuBarIcon: Bool {
        runtime.snapshot?.config.settings.showMenuBarIcon ?? !showsWindowAtLaunch
    }

    /// Saves `settings.showMenuBarIcon` (the user can also drag the icon out of the menu bar).
    func setShowsMenuBarIcon(_ shows: Bool) {
        guard shows != showsMenuBarIcon else { return }
        editor.model.updateSettings("Show Menu Bar Icon") { $0.showMenuBarIcon = shows }
    }

    // MARK: Onboarding (docs/07 §7)

    /// Marks the onboarding as done, so it doesn't open at launch again.
    func completeOnboarding() {
        guard !isUITest else { return }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Self.onboardingCompletedKey)
        defaults.set(false, forKey: Self.onboardingPendingKey)
        runtime.activity.write("STATE", "Onboarding completed")
    }

    // MARK: Advanced

    /// Selects the config folder in Finder.
    func revealConfigFolder() {
        NSWorkspace.shared.open(runtime.options.configURL.deletingLastPathComponent())
    }

    /// Settings ▸ Advanced ▸ Export Diagnostics…: the `mtctl doctor --export` zip (docs/09 §10),
    /// AppleScript and shell sources redacted.
    func exportDiagnostics() {
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "MagicTouch-Diagnostics-\(stamp).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let status = runtime.currentStatus()
        let configURL = runtime.options.configURL
        Task {
            do {
                let zip = try await AppDiagnostics.export(to: url, configURL: configURL, status: status)
                runtime.activity.write("STATE", "Exported diagnostics to \(zip.path)")
                NSWorkspace.shared.activateFileViewerSelecting([zip])
            } catch {
                editor.model.lastError = "Export Diagnostics: \(error.localizedDescription)"
            }
        }
    }

    /// Settings ▸ Advanced ▸ Reset Magic Touch…: backs up config.json and replaces it with the
    /// Starter Pack, turns Magic Touch on, ends a pause and the menu's dry run, and shows the
    /// onboarding at the next launch. The login item, permissions and trackpad settings are
    /// left alone. Returns whether it worked.
    @discardableResult
    func resetMagicTouch() -> Bool {
        let system = runtime.systemGestures
        let saved = editor.model.perform("Reset Magic Touch") { _ in try StarterPack.data(system: system) } != nil
        guard saved else { return false }
        runtime.setEnabled(true)
        runtime.setDryRun(false)
        runtime.pause(until: nil)
        if !isUITest {
            let defaults = UserDefaults.standard
            defaults.set(false, forKey: Self.onboardingCompletedKey)
            defaults.set(true, forKey: Self.onboardingPendingKey)
        }
        runtime.activity.write(
            "STATE", "Reset: config.json replaced with the Starter Pack (the old file is in Backups)")
        return true
    }
}

/// Switches the app between a menu-bar agent and a regular app (docs/07 §1): regular while a
/// window is open or while Settings ▸ Show Dock icon is on.
@MainActor
enum WindowPolicy {
    private static var openWindows = 0
    private static var keepsDockIcon = false

    static func windowOpened() {
        openWindows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    static func windowClosed() {
        openWindows = max(0, openWindows - 1)
        apply()
    }

    /// Follows `settings.showDockIcon`.
    static func setKeepsDockIcon(_ keeps: Bool) {
        guard keeps != keepsDockIcon else { return }
        keepsDockIcon = keeps
        apply()
    }

    private static func apply() {
        NSApp.setActivationPolicy(keepsDockIcon || openWindows > 0 ? .regular : .accessory)
    }
}
