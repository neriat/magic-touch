import ConfigModel
import Dispatch
import Foundation
import os

/// The config that is active, and where it came from.
public struct ConfigSnapshot: Sendable {
    /// Where the active config came from.
    public enum Source: Sendable, Hashable {
        /// The config file.
        case file
        /// A backup, because the file could not be loaded.
        case backup(URL)
        /// Built-in defaults (no file and none could be written).
        case defaults
    }

    /// The loaded config with its issues.
    public var loaded: LoadedConfig
    /// Where it came from.
    public var source: Source
    /// When it was loaded.
    public var loadedAt: Date

    /// The runnable config.
    public var config: MagicTouchConfig { loaded.config }
}

/// What a load or reload did.
public struct ConfigUpdate: Sendable {
    /// Why the load happened.
    public enum Kind: Sendable, Hashable {
        /// The first load.
        case initial
        /// The file changed (or a reload was requested).
        case reload
    }

    /// Why the load happened.
    public var kind: Kind
    /// The active config after the load (unchanged from before when ``error`` is set).
    public var snapshot: ConfigSnapshot?
    /// Set when the file could not be used; the previous config stays active.
    public var error: ConfigLoadError?
    /// Whether the load created the default config file.
    public var createdDefault: Bool
    /// Whether the active config changed.
    public var changed: Bool
}

/// Loads, watches, backs up and (rarely) writes `config.json` (docs/06 §1).
///
/// The store writes only when creating the default config, after a migration, and when the user
/// saves an edit in the rule editor (``saveEdit(_:expected:)``, docs/06 §1.2). File changes, including editors that save by renaming a new
/// file over the old one, are picked up within about 100 ms. A file that cannot be used keeps
/// the last valid config active.
@MainActor
public final class ConfigStore {
    /// `~/Library/Application Support/MagicTouch`.
    public nonisolated static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/MagicTouch", directoryHint: .isDirectory)
    }

    /// `~/Library/Application Support/MagicTouch/config.json`.
    public nonisolated static var defaultURL: URL { defaultDirectory.appending(path: "config.json") }

    /// How many backups are kept.
    public static let maxBackups = 20
    /// How long a burst of file events is coalesced before reloading.
    public static let reloadDebounce: Duration = .milliseconds(100)

    /// The config file.
    public let url: URL
    /// The backups folder.
    public let backupsDirectory: URL
    /// Whether the store may write (the default config, migrations and backups). `mtctl` passes
    /// `false`, except for `mtctl init`.
    public let allowsWriting: Bool
    /// What the validator may check.
    public let environment: ValidationEnvironment

    /// The active config.
    public private(set) var snapshot: ConfigSnapshot?
    /// The last load error, or `nil` when the file loaded.
    public private(set) var lastError: ConfigLoadError?
    /// Called on the main actor after every load or reload.
    public var onUpdate: ((ConfigUpdate) -> Void)?

    private var lastData: Data?
    private var source: (any DispatchSourceFileSystemObject)?
    private var rearmTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.magictouch.app", category: "config")

    /// Creates a store.
    public init(
        url: URL = ConfigStore.defaultURL, allowsWriting: Bool = true,
        environment: ValidationEnvironment = ValidationEnvironment()
    ) {
        self.url = url
        self.backupsDirectory = url.deletingLastPathComponent().appending(path: "Backups", directoryHint: .isDirectory)
        self.allowsWriting = allowsWriting
        self.environment = environment
    }

    // MARK: Loading

    /// Loads the file. When it does not exist and `defaultData` is given (and writing is
    /// allowed), writes the default config first.
    @discardableResult
    public func load(defaultData: (() throws -> Data)? = nil) -> ConfigUpdate {
        var created = false
        if !FileManager.default.fileExists(atPath: url.path), let defaultData, allowsWriting {
            do {
                try write(try defaultData())
                created = true
                logger.notice("Created default config at \(self.url.path, privacy: .public)")
            } catch {
                logger.error("Could not write the default config: \(String(describing: error), privacy: .public)")
            }
        }
        var update = apply(kind: .initial)
        update.createdDefault = created
        if update.snapshot == nil, update.error != nil, let backup = newestValidBackup() {
            snapshot = backup
            update.snapshot = backup
            update.changed = true
        }
        onUpdate?(update)
        return update
    }

    /// Reloads the file now. Unchanged content is not reported again unless `force` is set.
    @discardableResult
    public func reload(force: Bool = false) -> ConfigUpdate? {
        if !force, let data = try? Data(contentsOf: url), data == lastData, lastError == nil { return nil }
        let update = apply(kind: .reload)
        onUpdate?(update)
        return update
    }

    private func apply(kind: ConfigUpdate.Kind) -> ConfigUpdate {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            let reason =
                FileManager.default.fileExists(atPath: url.path)
                ? error.localizedDescription : "the file does not exist"
            return fail(.unreadable(path: url.path, reason: reason), kind: kind)
        }
        lastData = data
        do {
            let loaded = try ConfigLoader.load(data: data, environment: environment)
            if loaded.migrated, allowsWriting, let migrated = loaded.migratedJSON {
                migrate(original: data, to: migrated)
            }
            let snapshot = ConfigSnapshot(loaded: loaded, source: .file, loadedAt: Date())
            self.snapshot = snapshot
            lastError = nil
            if allowsWriting && loaded.errors.isEmpty { backUp(data) }
            return ConfigUpdate(kind: kind, snapshot: snapshot, error: nil, createdDefault: false, changed: true)
        } catch {
            return fail(error, kind: kind)
        }
    }

    private func fail(_ error: ConfigLoadError, kind: ConfigUpdate.Kind) -> ConfigUpdate {
        lastError = error
        logger.error("Config not loaded: \(error.description, privacy: .public)")
        return ConfigUpdate(kind: kind, snapshot: snapshot, error: error, createdDefault: false, changed: false)
    }

    // MARK: Writing

    /// Writes `data` atomically: to a temporary file, then `replaceItemAt`.
    public func write(_ data: Data) throws {
        guard allowsWriting else { throw CocoaError(.fileWriteNoPermission) }
        try Self.atomicWrite(data, to: url)
    }

    /// The file changed on disk after the editor read it.
    public struct ChangedOnDisk: Error, CustomStringConvertible {
        /// A message for the editor.
        public var description: String { "config.json changed on disk; the edit was not saved" }
    }

    /// Saves an edit the user made in the app (docs/06 §1.2): backs up the file as it is now,
    /// writes `data` atomically and reloads at once, so the runtime and the editor see the
    /// change without waiting for the file watcher. When `expected` is given and the file no
    /// longer has that content (an external edit raced the GUI), nothing is written.
    @discardableResult
    public func saveEdit(_ data: Data, expected: Data? = nil) throws -> ConfigUpdate? {
        guard allowsWriting else { throw CocoaError(.fileWriteNoPermission) }
        let current = try? Data(contentsOf: url)
        if let expected, current != expected { throw ChangedOnDisk() }
        if let current { backUp(current) }
        try write(data)
        logger.notice("Saved an edit from the rule editor (\(data.count) bytes)")
        return reload()
    }

    /// Writes `config` in the verbose form.
    public func save(_ config: MagicTouchConfig) throws {
        try write(try ConfigWriter.encode(config))
    }

    /// Writes `data` to `url` atomically, creating the folder if needed.
    public nonisolated static func atomicWrite(_ data: Data, to url: URL) throws {
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temporary)
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: url)
        }
    }

    private func migrate(original: Data, to migrated: JSONValue) {
        do {
            try writeBackup(original, suffix: "pre-migration")
            let data = try ReadableJSON.format(JSONEncoder().encode(migrated))
            try write(data)
            lastData = data
            logger.notice("Migrated config.json to schemaVersion \(MagicTouchConfig.currentSchemaVersion)")
        } catch {
            logger.error("Migration could not be saved: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Backups

    /// The backups, newest first.
    public func backups() -> [URL] {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("config-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Keeps a copy of a valid config, unless the newest backup has the same content.
    private func backUp(_ data: Data) {
        if let newest = backups().first, let previous = try? Data(contentsOf: newest), previous == data { return }
        do {
            try writeBackup(data, suffix: nil)
        } catch {
            logger.error("Backup failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func writeBackup(_ data: Data, suffix: String?) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS'Z'"
        // Two backups in the same millisecond must not overwrite each other: move the stamp on.
        var date = Date()
        var name: String { "config-\(formatter.string(from: date))\(suffix.map { "-\($0)" } ?? "").json" }
        while FileManager.default.fileExists(atPath: backupsDirectory.appending(path: name).path) {
            date += 0.001
        }
        try Self.atomicWrite(data, to: backupsDirectory.appending(path: name))
        for old in backups().dropFirst(Self.maxBackups) { try? FileManager.default.removeItem(at: old) }
    }

    private func newestValidBackup() -> ConfigSnapshot? {
        for backup in backups() {
            guard let data = try? Data(contentsOf: backup),
                let loaded = try? ConfigLoader.load(data: data, environment: environment)
            else { continue }
            logger.notice("Loaded backup \(backup.lastPathComponent, privacy: .public)")
            return ConfigSnapshot(loaded: loaded, source: .backup(backup), loadedAt: Date())
        }
        return nil
    }

    // MARK: Watching

    /// Watches the file and reloads on change. Handles rename-and-replace saves by re-arming.
    public func startWatching() {
        stopWatching()
        arm()
    }

    /// Stops watching.
    public func stopWatching() {
        source?.cancel()
        source = nil
        rearmTask?.cancel()
        rearmTask = nil
    }

    /// Whether the file is being watched right now (false while waiting for a replaced file).
    public var isWatching: Bool { source != nil }

    private func arm() {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            scheduleRearm()
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .extend, .attrib, .link, .revoke],
            queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source else { return }
                let events = source.data
                if !events.isDisjoint(with: [.delete, .rename, .revoke]) {
                    // The file was replaced or removed: watch the new one when it appears.
                    self.source?.cancel()
                    self.source = nil
                    self.scheduleRearm()
                }
                self.scheduleReload()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func scheduleRearm() {
        rearmTask?.cancel()
        rearmTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                if FileManager.default.fileExists(atPath: self.url.path) {
                    self.rearmTask = nil
                    self.arm()
                    self.scheduleReload()
                    return
                }
            }
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: ConfigStore.reloadDebounce)
            guard let self, !Task.isCancelled else { return }
            self.reloadTask = nil
            self.reload()
        }
    }
}
