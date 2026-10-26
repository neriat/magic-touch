import ActionKit
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import MTSBridge
import Observation
import SystemIntegration
import TouchCore
import os

extension MagicTouchRuntime {
    /// Where frames come from.
    public enum Source {
        /// The real trackpads through MultitouchSupport.
        case live
        /// A given touch source (for example a fake one in UI tests).
        case touchSource(any TouchSource)
        /// Frames passed to ``play(_:drain:speed:)`` (simulate and replay).
        case manual
    }

    /// How the runtime is set up.
    public struct Options {
        /// The config file.
        public var configURL: URL
        /// Where frames come from.
        public var source: Source
        /// Run actions. `false` is a dry run: gestures are recognized and logged only.
        public var execute: Bool
        /// The activity log file, or `nil` for no file.
        public var logFileURL: URL?
        /// The status file, or `nil` for none.
        public var statusFileURL: URL?
        /// Whether the config store may write (default config, backups, migrations).
        public var allowsConfigWrites: Bool
        /// Reload the config when the file changes.
        public var watchConfig: Bool
        /// Pretend this app is frontmost.
        public var frontmostOverride: String?
        /// Where enabled, paused and the menu's dry run persist (the app's `UserDefaults`).
        public var stateStore: UserDefaults?
        /// The version shown in the log and the status file.
        public var appVersion: String
        /// Publish every engine output as ``RuntimeEvent/engine(_:)`` (for `mtctl`).
        public var emitsEngineOutputs: Bool
        /// Raise issues for missing permissions (the app does; `mtctl` checks them itself).
        public var reportsPermissionIssues: Bool
        /// Run the `EventSuppressor` event tap (the app does; docs/09 §3).
        public var suppressesEvents: Bool
        /// Publish the engine's claim into this cell instead of a new one (the app's debug
        /// simulation, docs/13 §9).
        public var claimCell: ClaimStateCell?
        /// Read physical presses with a listen-only tap (`mtctl listen`, docs/13 §12). The app's
        /// event tap records them itself.
        public var listensForPresses = false
        /// Reads the built-in trackpad gestures for the conflict analysis (docs/09 §4). Tests
        /// pass a fixed list, so results don't depend on the machine's settings.
        public var systemGestures: @Sendable () -> [SystemGesture] = { SystemGestureReader.read() }
        /// Reads the login item's state for the status file (the app passes `LoginItem.state`).
        public var loginItemState: (@MainActor () -> LoginItem.State)?

        /// Creates options.
        public init(
            configURL: URL = ConfigStore.defaultURL, source: Source = .live, execute: Bool = false,
            logFileURL: URL? = nil, statusFileURL: URL? = nil, allowsConfigWrites: Bool = false,
            watchConfig: Bool = false, frontmostOverride: String? = nil, stateStore: UserDefaults? = nil,
            appVersion: String = "dev", emitsEngineOutputs: Bool = false, reportsPermissionIssues: Bool = false,
            suppressesEvents: Bool = false, claimCell: ClaimStateCell? = nil
        ) {
            self.configURL = configURL
            self.source = source
            self.execute = execute
            self.logFileURL = logFileURL
            self.statusFileURL = statusFileURL
            self.allowsConfigWrites = allowsConfigWrites
            self.watchConfig = watchConfig
            self.frontmostOverride = frontmostOverride
            self.stateStore = stateStore
            self.appVersion = appVersion
            self.emitsEngineOutputs = emitsEngineOutputs
            self.reportsPermissionIssues = reportsPermissionIssues
            self.suppressesEvents = suppressesEvents
            self.claimCell = claimCell
        }

        /// The app's options: live input, actions, log and status files, config watching.
        public static func app(version: String, stateStore: UserDefaults?, source: Source = .live) -> Options {
            Options(
                source: source, execute: true, logFileURL: ActivityLog.defaultURL,
                statusFileURL: RuntimeStatus.defaultURL,
                allowsConfigWrites: true, watchConfig: true, stateStore: stateStore, appVersion: version,
                reportsPermissionIssues: true, suppressesEvents: true)
        }
    }

    /// The side-effect services actions use. Tests replace them with fakes.
    public struct Services {
        /// Posts synthetic events.
        public var poster: any EventPoster
        /// Opens apps, URLs and files.
        public var workspace: any WorkspaceService
        /// Runs scripts.
        public var scripts: any ScriptRunner
        /// Moves windows.
        public var windows: any WindowManager
        /// System commands.
        public var system: any SystemCommandService
        /// Permission and Secure Input checks.
        public var permissions: any PermissionReading

        /// Creates services.
        public init(
            poster: any EventPoster, workspace: any WorkspaceService, scripts: any ScriptRunner,
            windows: any WindowManager, system: any SystemCommandService, permissions: any PermissionReading
        ) {
            self.poster = poster
            self.workspace = workspace
            self.scripts = scripts
            self.windows = windows
            self.system = system
            self.permissions = permissions
        }

        /// The real services. Command-line tools pass `commandLine: true` (see ``LiveScriptRunner``).
        @MainActor public static func live(commandLine: Bool = false) -> Services {
            let poster = CGEventPoster()
            return Services(
                poster: poster, workspace: LiveWorkspace(),
                scripts: LiveScriptRunner(appleScriptOnMainThread: commandLine), windows: AXWindowManager(),
                system: LiveSystemCommands(poster: poster), permissions: LivePermissions())
        }
    }
}
