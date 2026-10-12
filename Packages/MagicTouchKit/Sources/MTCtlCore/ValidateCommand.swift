import ActionKit
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import SystemIntegration

/// The result of checking a config file: the loader's issues plus engine availability and
/// built-in gesture conflicts.
struct ConfigCheck {
    var loaded: LoadedConfig?
    var fatal: ConfigLoadError?
    var issues: [ConfigIssue] = []

    var errorCount: Int { issues.filter { $0.severity == .error }.count + (fatal == nil ? 0 : 1) }
    var warningCount: Int { issues.filter { $0.severity == .warning }.count }
    var infoCount: Int { issues.filter { $0.severity == .info }.count }

    /// Loads and checks the file at `url` against the current built-in gesture settings.
    /// Throws when the file does not exist.
    static func run(url: URL, systemGestures: [SystemGesture] = SystemGestureReader.read()) throws(CommandFailure)
        -> ConfigCheck
    {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CommandFailure("\(url.path) does not exist (create it with mtctl init)")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CommandFailure("cannot read \(url.path): \(error.localizedDescription)")
        }
        var check = ConfigCheck()
        do {
            let loaded = try ConfigLoader.load(
                data: data, environment: ValidationEnvironment(appExists: { LiveWorkspace.isInstalled($0) }))
            check.loaded = loaded
            check.issues = loaded.issues + engineIssues(loaded) + conflictIssues(loaded, systemGestures: systemGestures)
        } catch {
            check.fatal = error
        }
        return check
    }

    /// Rules the engine cannot run in this build.
    static func engineIssues(_ loaded: LoadedConfig) -> [ConfigIssue] {
        let compiled = CompiledRuleSet(config: loaded.config)
        return compiled.invalid.map { invalid in
            let path = loaded.rulePaths[invalid.id] ?? "rules"
            return ConfigIssue.warning(path, rule: invalid.name, field: "trigger", invalid.message)
        }
    }

    /// The `ConflictAnalyzer` findings (docs/04 §9) against the built-in gestures (docs/09 §4).
    static func conflictIssues(_ loaded: LoadedConfig, systemGestures: [SystemGesture]) -> [ConfigIssue] {
        ConflictAnalyzer.analyze(loaded.config, systemGestures: systemGestures).map { conflict in
            ConfigIssue(
                severity: conflict.severity, path: loaded.rulePaths[conflict.ruleID] ?? "rules",
                ruleName: conflict.ruleName, message: conflict.message)
        }
    }
}

/// `mtctl validate [path] [--json]` (docs/13 §2).
enum ValidateCommand {
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(arguments, flags: ["json"], options: ["config"], maxPositionals: 1)
        let url = configURL(parsed.positionals.first ?? parsed.value("config"))
        let check = try ConfigCheck.run(url: url)
        let json = parsed.has("json")

        if let fatal = check.fatal {
            if json {
                Console.json(["severity": "error", "path": "", "message": fatal.description])
                Console.json(["summary": true, "valid": false, "errors": 1, "warnings": 0, "path": url.path])
            } else {
                print("✘ \(url.lastPathComponent): \(fatal.description)")
                print("✘ config invalid — the app keeps running with the last valid rules")
            }
            return .configInvalid
        }
        let loaded = check.loaded
        for issue in check.issues {
            if json {
                var object: [String: Any] = [
                    "severity": issue.severity.rawValue, "path": issue.path, "message": issue.message,
                ]
                if let rule = issue.ruleName { object["rule"] = rule }
                if let field = issue.field { object["field"] = field }
                Console.json(object)
            } else {
                print(issue.description)
            }
        }
        let valid = loaded?.config.rules.count ?? 0
        let errors = check.errorCount
        let warnings = check.warningCount
        let notes = check.infoCount
        if json {
            Console.json([
                "summary": true, "valid": errors == 0, "rules": loaded?.totalRules ?? 0, "validRules": valid,
                "errors": errors, "warnings": warnings, "notes": notes, "path": url.path,
            ])
        } else {
            let mark = errors == 0 ? "✔" : "✘"
            print(
                "\(mark) \(valid) rule\(valid == 1 ? "" : "s") valid, \(errors) error\(errors == 1 ? "" : "s"), "
                    + "\(warnings) warning\(warnings == 1 ? "" : "s")"
                    + (notes > 0 ? ", \(notes) note\(notes == 1 ? "" : "s")" : ""))
        }
        return errors == 0 ? .success : .configInvalid
    }
}

/// `mtctl init [--force] [--config path]` (docs/13 §2).
enum InitCommand {
    static func run(_ arguments: [String]) throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(arguments, flags: ["force"], options: ["config"], maxPositionals: 1)
        let url = configURL(parsed.positionals.first ?? parsed.value("config"))
        if FileManager.default.fileExists(atPath: url.path) && !parsed.has("force") {
            throw CommandFailure("\(url.path) already exists; pass --force to replace it")
        }
        do {
            let starter = StarterPack.build(system: SystemGestureReader.read())
            try ConfigStore.atomicWrite(try ConfigWriter.encode(starter.config), to: url)
            print("✔ wrote the Starter Pack to \(url.path)")
            for decision in starter.decisions {
                print("  ⚠ \"\(decision.ruleName)\" written disabled: \(decision.reason)")
            }
        } catch {
            throw CommandFailure("could not write \(url.path): \(error)")
        }
        return .success
    }
}

/// The config URL from an argument, or the app's default.
func configURL(_ path: String?) -> URL {
    guard let path else { return ConfigStore.defaultURL }
    let expanded = (path as NSString).expandingTildeInPath
    return URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        .standardizedFileURL
}
