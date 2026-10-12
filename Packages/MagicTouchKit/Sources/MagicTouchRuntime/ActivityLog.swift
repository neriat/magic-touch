import ConfigModel
import Foundation
import os

/// A problem the user can act on (docs/02 §6). Shown in the menu, the log and `mtctl doctor`.
public struct Issue: Sendable, Hashable, Codable, Identifiable {
    /// How bad it is.
    public enum Severity: String, Sendable, Hashable, Codable {
        /// Something does not work.
        case error
        /// Something may not work as expected.
        case warning
    }

    /// What the menu item does.
    public enum Fix: String, Sendable, Hashable, Codable {
        /// Open System Settings ▸ Privacy & Security ▸ Accessibility.
        case openAccessibilitySettings
        /// Open System Settings ▸ Trackpad.
        case openTrackpadSettings
        /// Open config.json.
        case openConfig
        /// Open the log file.
        case openLog
        /// Relaunch the app.
        case relaunch
        /// Open System Settings ▸ Privacy & Security ▸ Input Monitoring.
        case openInputMonitoringSettings
        /// Open System Settings ▸ General ▸ Login Items.
        case openLoginItems
        /// Nothing to do.
        case none
    }

    /// A stable key, such as `permission.accessibility` or `config.file`.
    public var id: String
    /// How bad it is.
    public var severity: Severity
    /// What is wrong.
    public var message: String
    /// How to fix it.
    public var fixHint: String?
    /// What the menu item does.
    public var fix: Fix

    /// Creates an issue.
    public init(id: String, severity: Severity, message: String, fixHint: String? = nil, fix: Fix = .none) {
        self.id = id
        self.severity = severity
        self.message = message
        self.fixHint = fixHint
        self.fix = fix
    }
}

/// One fired gesture, for the Recent menu, the status file and `mtctl`.
public struct TriggerRecord: Sendable, Hashable, Codable, Identifiable {
    /// A unique ID.
    public var id: UUID
    /// When it fired.
    public var date: Date
    /// The rule.
    public var ruleID: UUID
    /// The rule's name.
    public var ruleName: String
    /// The trigger, such as "3·tap, Whole Pad".
    public var trigger: String
    /// The gesture phrase, such as "3-finger tap".
    public var gesture: String
    /// The action, such as "mouseClick(middle)".
    public var action: String
    /// "discrete", or "step +1" for continuous steps.
    public var kind: String
    /// Recognized but not executed.
    public var dryRun: Bool
    /// "ok", "skipped (…)" or "failed: …".
    public var result: String
    /// Whether the action ran successfully.
    public var ok: Bool
    /// How long the action took, in milliseconds.
    public var durationMs: Double?
    /// How the action was carried out.
    public var details: [String]
    /// Script output, truncated.
    public var output: String?
}

/// The activity log (docs/02 §6): one human-readable line per event in
/// `~/Library/Logs/MagicTouch/magictouch.log` (rotated at 5 MB, 3 files kept), mirrored to
/// `os.Logger`, plus the recent triggers and the current issues.
@MainActor
public final class ActivityLog {
    /// `~/Library/Logs/MagicTouch/magictouch.log`.
    public nonisolated static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/MagicTouch/magictouch.log")
    }

    /// The size at which the log rotates.
    public static let maxFileSize = 5 * 1024 * 1024
    /// How many files are kept, including the current one.
    public static let keptFiles = 3
    /// How many recent triggers are kept in memory.
    public static let maxRecent = 50

    /// The log file, or `nil` when logging to a file is off.
    public let fileURL: URL?
    /// The most recent triggers, newest first.
    public private(set) var recent: [TriggerRecord] = []
    /// The current issues, in the order they were raised.
    public private(set) var issues: [Issue] = []
    /// Called after every line is written (for `mtctl` echo and tests).
    public var onLine: ((String) -> Void)?
    /// Which lines reach the log file (`settings.logLevel`, docs/06 §2): `debug` and `info` keep
    /// every line; `notice` leaves out MISSED and STEP lines; `error` keeps only START, CONFIG and
    /// ISSUE lines. The unified log always gets every line.
    public var level: LogLevel = .info

    private var handle: FileHandle?
    private let logger = Logger(subsystem: "com.magictouch.app", category: "activity")
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    /// Creates a log. With `fileURL` `nil`, lines go only to `os.Logger` and ``onLine``.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    // MARK: Lines

    /// Writes one line such as `2026-10-12 10:02:13.412  FIRED   "Middle Click" …`.
    public func write(_ tag: String, _ message: String, date: Date = Date()) {
        let paddedTag = tag.padding(toLength: 7, withPad: " ", startingAt: 0)
        let line = "\(Self.timestampFormatter.string(from: date))  \(paddedTag) \(message)"
        switch tag {
        case "ISSUE": logger.error("\(line, privacy: .public)")
        case "MISSED": logger.debug("\(line, privacy: .public)")
        default: logger.info("\(line, privacy: .public)")
        }
        if Self.keeps(tag, at: level) { appendToFile(line) }
        onLine?(line)
    }

    /// Whether a line tagged `tag` goes to the file at `level`.
    public static func keeps(_ tag: String, at level: LogLevel) -> Bool {
        switch level {
        case .debug, .info: true
        case .notice: tag != "MISSED" && tag != "STEP"
        case .error: ["START", "CONFIG", "ISSUE"].contains(tag)
        }
    }

    /// Records a fired gesture and writes its FIRED (or STEP) line.
    public func fired(_ record: TriggerRecord) {
        recent.insert(record, at: 0)
        if recent.count > Self.maxRecent { recent.removeLast(recent.count - Self.maxRecent) }
        let duration = record.durationMs.map { String(format: " %.1fms", $0) } ?? ""
        let dryRun = record.dryRun ? " (dry run)" : ""
        if record.kind == "discrete" {
            write(
                "FIRED",
                "\"\(record.ruleName)\" (\(record.trigger)) → \(record.action) \(record.result)\(duration)\(dryRun)",
                date: record.date)
        } else {
            write(
                "STEP", "\"\(record.ruleName)\" \(record.kind) → \(record.action) \(record.result)\(dryRun)",
                date: record.date)
        }
    }

    // MARK: Issues

    /// Adds or replaces an issue. Returns whether the list changed.
    @discardableResult
    public func raise(_ issue: Issue) -> Bool {
        if let index = issues.firstIndex(where: { $0.id == issue.id }) {
            guard issues[index] != issue else { return false }
            issues[index] = issue
        } else {
            issues.append(issue)
        }
        let message = issue.message.hasSuffix(".") ? String(issue.message.dropLast()) : issue.message
        write("ISSUE", message + (issue.fixHint.map { ". Fix: \($0)" } ?? ""))
        return true
    }

    /// Removes an issue. Returns whether it was there.
    @discardableResult
    public func clear(_ id: String) -> Bool {
        guard let index = issues.firstIndex(where: { $0.id == id }) else { return false }
        issues.remove(at: index)
        return true
    }

    /// Removes every issue whose ID starts with `prefix`. Returns whether any was removed.
    @discardableResult
    public func clear(prefix: String) -> Bool {
        let before = issues.count
        issues.removeAll { $0.id.hasPrefix(prefix) }
        return issues.count != before
    }

    // MARK: File

    private func appendToFile(_ line: String) {
        guard let fileURL else { return }
        if handle == nil { openFile(fileURL) }
        guard let handle else { return }
        do {
            try handle.write(contentsOf: Data((line + "\n").utf8))
            if try handle.offset() > UInt64(Self.maxFileSize) { rotate(fileURL) }
        } catch {
            logger.error("Could not write the log file: \(String(describing: error), privacy: .public)")
            try? handle.close()
            self.handle = nil
        }
    }

    private func openFile(_ url: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    /// magictouch.log → magictouch.1.log → magictouch.2.log; the oldest is deleted.
    private func rotate(_ url: URL) {
        try? handle?.close()
        handle = nil
        let manager = FileManager.default
        let base = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        func numbered(_ index: Int) -> URL { folder.appending(path: "\(base).\(index).log") }
        try? manager.removeItem(at: numbered(Self.keptFiles - 1))
        for index in stride(from: Self.keptFiles - 2, through: 1, by: -1) {
            try? manager.moveItem(at: numbered(index), to: numbered(index + 1))
        }
        try? manager.moveItem(at: url, to: numbered(1))
    }

    /// The rotated files, newest first (for tests and diagnostics).
    public var rotatedFiles: [URL] {
        guard let fileURL else { return [] }
        let base = fileURL.deletingPathExtension().lastPathComponent
        let folder = fileURL.deletingLastPathComponent()
        return (1..<Self.keptFiles).map { folder.appending(path: "\(base).\($0).log") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
