import Foundation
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
