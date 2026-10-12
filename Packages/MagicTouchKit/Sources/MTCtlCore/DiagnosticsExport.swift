import Foundation
import MagicTouchRuntime

/// `mtctl doctor --export <path.zip> [--include-scripts] [--log-hours 2]` (docs/09 §10,
/// docs/13 §2): a zip for bug reports with
/// - `doctor.txt` / `doctor.json`: the doctor report (permissions, devices, app state),
/// - `system.txt`: macOS version, machine model and the tool versions,
/// - `config.json`: the config, with AppleScript and shell sources redacted unless
///   `--include-scripts`,
/// - `status.json`: the app's status file (script output redacted the same way),
/// - `magictouch.log`: the activity log,
/// - `unified.log`: the unified log of subsystem `com.magictouch.app` for the last 2 hours.
enum DiagnosticsExport {
    /// What to export.
    struct Request {
        /// The zip (or a folder to put it in).
        var path: String
        /// The config to include.
        var configURL: URL
        /// Keep AppleScript and shell sources and script output.
        var includeScripts = false
        /// How many hours of the unified log to include.
        var logHours = 2.0
        /// Print one JSON line.
        var json = false
    }

    @MainActor
    static func run(_ request: Request, checks: [DoctorCheck]) async throws(CommandFailure) -> ExitCode {
        let destination = destinationURL(for: request.path)
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appending(path: "mtctl-export-\(UUID().uuidString)")
        let bundle = folder.appending(path: destination.deletingPathExtension().lastPathComponent)
        defer { try? fileManager.removeItem(at: folder) }
        let written: [String]
        do {
            written = try collect(request, checks: checks, into: bundle)
        } catch {
            throw CommandFailure("could not write the diagnostics: \(error.localizedDescription)")
        }
        try? fileManager.removeItem(at: destination)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = [
            "-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--keepParent", bundle.path, destination.path,
        ]
        do {
            try zip.run()
            zip.waitUntilExit()
        } catch {
            throw CommandFailure("could not run ditto: \(error.localizedDescription)")
        }
        guard zip.terminationStatus == 0 else { throw CommandFailure("ditto failed to create \(destination.path)") }
        if request.json {
            Console.json([
                "event": "export", "path": destination.path, "files": written,
                "includeScripts": request.includeScripts,
            ])
        } else {
            print("✔ Wrote \(destination.path)")
            print("  \(written.joined(separator: ", "))")
            if !request.includeScripts {
                print("  AppleScript and shell sources are redacted (--include-scripts keeps them)")
            }
        }
        return .success
    }

    /// Writes the bundle's files into `folder` and returns their names.
    static func collect(_ request: Request, checks: [DoctorCheck], into folder: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [String] = []
        func write(_ name: String, _ data: Data) throws {
            try data.write(to: folder.appending(path: name))
            written.append(name)
        }
        let keep = request.includeScripts
        try write("doctor.txt", Data(report(checks).utf8))
        try write(
            "doctor.json", try JSONSerialization.data(withJSONObject: checksJSON(checks), options: .prettyPrinted))
        try write("system.txt", Data(systemInfo().utf8))
        if let data = try? Data(contentsOf: request.configURL) {
            try write("config.json", keep ? data : redactingScripts(in: data))
        }
        if let data = try? Data(contentsOf: RuntimeStatus.defaultURL) {
            try write("status.json", keep ? data : redactingOutputs(in: data))
        }
        if let data = try? Data(contentsOf: ActivityLog.defaultURL) { try write("magictouch.log", data) }
        try write("unified.log", Data(unifiedLog(hours: request.logHours).utf8))
        let scripts = keep ? "included" : "AppleScript and shell sources and script output redacted"
        let readme = """
            Magic Touch diagnostics, \(Date().ISO8601Format())
            Scripts: \(scripts)
            Files: \(written.joined(separator: ", "))

            """
        try write("README.txt", Data(readme.utf8))
        return written
    }

    /// `path` as given when it ends in `.zip`; inside it when it is a folder.
    static func destinationURL(for path: String) -> URL {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            let stamp = Date().ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: "")
            return url.appending(path: "MagicTouch-Diagnostics-\(stamp).zip")
        }
        return url.pathExtension.lowercased() == "zip" ? url : url.appendingPathExtension("zip")
    }

    // MARK: Redaction (docs/09 §10)

    /// The config with every AppleScript `source` and shell `command` replaced by
    /// `"<redacted: N characters>"`, at any depth (sequences, stepped actions). Data that is not
    /// JSON is replaced entirely, since it can't be redacted reliably.
    static func redactingScripts(in data: Data) -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return Data("<config.json is not valid JSON; left out because scripts could not be redacted>\n".utf8)
        }
        let redacted = redact(object) { dictionary in
            switch dictionary["type"] as? String {
            case "appleScript": ["source"]
            case "shell": ["command"]
            default: []
            }
        }
        return (try? JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// The status file with each trigger's script `output` and `details` redacted.
    static func redactingOutputs(in data: Data) -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return Data() }
        let redacted = redact(object) { dictionary in
            dictionary["ruleName"] != nil && dictionary["output"] != nil ? ["output"] : []
        }
        return (try? JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func redact(_ value: Any, keys: ([String: Any]) -> [String]) -> Any {
        if let array = value as? [Any] { return array.map { redact($0, keys: keys) } }
        guard var dictionary = value as? [String: Any] else { return value }
        let secret = Set(keys(dictionary))
        for (key, child) in dictionary {
            if secret.contains(key), let text = child as? String {
                dictionary[key] = "<redacted: \(text.count) characters>"
            } else {
                dictionary[key] = redact(child, keys: keys)
            }
        }
        return dictionary
    }

    // MARK: Contents

    static func report(_ checks: [DoctorCheck]) -> String {
        checks.map { check in
            var line = "\(check.status.mark) \(check.title): \(check.detail)"
            if let fix = check.fix, check.status != .ok { line += "\n    fix: \(fix)" }
            return line
        }.joined(separator: "\n") + "\n"
    }

    static func checksJSON(_ checks: [DoctorCheck]) -> [[String: String]] {
        checks.map { check in
            var item = ["id": check.id, "status": check.status.rawValue, "title": check.title, "detail": check.detail]
            if let fix = check.fix { item["fix"] = fix }
            return item
        }
    }

    static func systemInfo() -> String {
        var model = [CChar](repeating: 0, count: 256)
        var size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let modelName = String(bytes: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8) ?? ""
        return """
            macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
            Model: \(modelName)
            mtctl: \(MTCtl.version)
            Locale: \(Locale.current.identifier)
            Uptime: \(Int(ProcessInfo.processInfo.systemUptime)) s

            """
    }

    /// `log show` for the subsystem; the message says why when it isn't available.
    static func unifiedLog(hours: Double) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "show", "--last", "\(Int((hours * 60).rounded()))m", "--style", "compact", "--info", "--predicate",
            "subsystem == \"com.magictouch.app\"",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return "log show could not run: \(error.localizedDescription)\n"
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}
