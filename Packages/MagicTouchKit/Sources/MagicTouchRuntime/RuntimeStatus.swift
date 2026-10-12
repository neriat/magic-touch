import Foundation
import GestureEngine
import SystemIntegration

/// The app status file, `~/Library/Application Support/MagicTouch/status.json` (docs/13 §5).
///
/// The running app writes it at most once per second, only when something changed. `mtctl
/// doctor` reads it; `mtctl` never sends commands to the app.
public struct RuntimeStatus: Sendable, Codable, Hashable {
    /// The format version.
    public static let formatVersion = 1

    /// The running process.
    public struct Process: Sendable, Codable, Hashable {
        /// The process ID.
        public var pid: Int32
        /// The app version.
        public var version: String
        /// The app bundle path.
        public var bundlePath: String
        /// How the app is signed.
        public var signing: CodeSigningInfo?
        /// When the runtime started.
        public var startedAt: Date
        /// Whether this is a Debug build (which honors the `magictouch://debug/…` routes that
        /// `mtctl simulate --via-app` uses). `nil` from apps older than 1.0.
        public var debugBuild: Bool?
    }

    /// One device.
    public struct Device: Sendable, Codable, Hashable {
        /// The device ID.
        public var id: UInt64
        /// The name.
        public var name: String
        /// Built-in or external.
        public var builtIn: Bool
        /// Whether it is delivering frames.
        public var running: Bool
    }

    /// The config state.
    public struct Config: Sendable, Codable, Hashable {
        /// The config path.
        public var path: String
        /// Rules in the file.
        public var rules: Int
        /// Rules the engine runs.
        public var active: Int
        /// Rules skipped because of errors (or gestures not available yet).
        public var skipped: Int
        /// The load error, when the file could not be used (the last valid rules stay active).
        public var error: String?
        /// When the active config was loaded.
        public var loadedAt: Date?
    }

    /// The event tap (docs/09 §3).
    public struct EventTap: Sendable, Codable, Hashable {
        /// `notStarted`, `running (hid level)`, `running (session level)`, `failed: …`, `stopped`.
        public var state: String
        /// How often macOS disabled the tap and it was re-enabled.
        public var reenabled: Int?
        /// The debug simulation (docs/13 §9): `running`, `claimed`, `finished: …`.
        public var debugSimulation: String?

        /// Creates the description.
        public init(state: String, reenabled: Int? = nil, debugSimulation: String? = nil) {
            self.state = state
            self.reenabled = reenabled
            self.debugSimulation = debugSimulation
        }
    }

    /// Suppression counters (docs/09 §3). The breakdown is optional so an older status file
    /// still reads.
    public struct Suppression: Sendable, Codable, Hashable {
        /// Scroll events that reached apps in a sequence that was then claimed.
        public var leaked: Int
        /// Events swallowed (all kinds).
        public var swallowed: Int
        /// Scroll events swallowed during claims.
        public var scroll: Int?
        /// Momentum events of suppressed sequences swallowed.
        public var momentum: Int?
        /// Gesture-family events swallowed.
        public var gestures: Int?
        /// Mouse down/up events swallowed.
        public var clicks: Int?

        /// Creates counters.
        public init(
            leaked: Int, swallowed: Int, scroll: Int? = nil, momentum: Int? = nil, gestures: Int? = nil,
            clicks: Int? = nil
        ) {
            self.leaked = leaked
            self.swallowed = swallowed
            self.scroll = scroll
            self.momentum = momentum
            self.gestures = gestures
            self.clicks = clicks
        }
    }

    /// The profiles that apply to the frontmost app (docs/04 §8).
    public struct Profiles: Sendable, Codable, Hashable {
        /// The active profiles, app-specific first.
        public var active: [String]
        /// The "disable in apps" profile that turns every gesture off in this app.
        public var disabledBy: String?

        /// Creates the description.
        public init(active: [String], disabledBy: String? = nil) {
            self.active = active
            self.disabledBy = disabledBy
        }

        /// Copies a resolved ``ProfileActivity``.
        public init(_ activity: ProfileActivity) {
            self.init(active: activity.active, disabledBy: activity.disabledBy)
        }
    }

    /// Ignore after typing (docs/09 §5).
    public struct Typing: Sendable, Codable, Hashable {
        /// `settings.ignoreAfterTypingMs` (0 is off).
        public var ignoreAfterMs: Int
        /// The keyboard tap: `running`, `failed: …`, `notStarted`, `stopped`, `off`.
        public var tap: String
    }

    /// The device watchdog (docs/03 §5).
    public struct Watchdog: Sendable, Codable, Hashable {
        /// How many devices it restarted since launch.
        public var restarts: Int
    }

    /// The format version.
    public var version: Int
    /// When the file was written.
    public var updatedAt: Date
    /// The process.
    public var process: Process
    /// The global switch.
    public var enabled: Bool
    /// Paused until this date.
    public var pausedUntil: Date?
    /// Whether it is paused right now.
    public var paused: Bool
    /// Global dry run (menu or config).
    public var dryRun: Bool
    /// Accessibility, Input Monitoring.
    public var permissions: [String: String]
    /// Touch input status.
    public var touch: String
    /// The devices.
    public var devices: [Device]
    /// The config.
    public var config: Config
    /// The issues.
    public var issues: [Issue]
    /// The event tap.
    public var eventTap: EventTap
    /// Suppression counters.
    public var suppression: Suppression
    /// The last 20 triggers, newest first.
    public var recentTriggers: [TriggerRecord]
    /// The frontmost app's bundle ID (M5).
    public var frontmost: String?
    /// The profiles that apply to it (M5).
    public var profiles: Profiles?
    /// Launch at login: `enabled`, `requiresApproval`, `notRegistered`, `notFound` (M5).
    public var loginItem: String?
    /// Why the engine is held: `sleeping`, `userSwitched`, `screenLocked` (M5).
    public var suspended: [String]?
    /// Ignore after typing (M5).
    public var typing: Typing?
    /// Whether the system's tap to click is on (M5; click suppression follows it).
    public var tapToClick: Bool?
    /// The device watchdog (M5).
    public var watchdog: Watchdog?

    /// `~/Library/Application Support/MagicTouch/status.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/MagicTouch/status.json")
    }

    /// Reads a status file.
    public static func read(from url: URL = RuntimeStatus.defaultURL) throws -> RuntimeStatus {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RuntimeStatus.self, from: Data(contentsOf: url))
    }

    /// Encodes the status as pretty-printed JSON.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Whether the process that wrote the file is still running.
    public var isProcessAlive: Bool {
        kill(process.pid, 0) == 0
    }
}
