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

    /// Loads and checks the file at `url`. Throws when the file does not exist.
    static func run(url: URL) throws(CommandFailure) -> ConfigCheck {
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
            check.issues = loaded.issues + engineIssues(loaded) + conflictIssues(loaded)
        } catch {
            check.fatal = error
        }
        return check
    }

    /// Rules the engine cannot run in this build (gesture types that arrive later).
    static func engineIssues(_ loaded: LoadedConfig) -> [ConfigIssue] {
        let compiled = CompiledRuleSet(config: loaded.config)
        return compiled.invalid.map { invalid in
            let path = loaded.rulePaths[invalid.id] ?? "rules"
            let message =
                invalid.message.contains("not supported yet")
                ? "\(invalid.message) — the rule is skipped until its recognizer ships (M4)" : invalid.message
            return ConfigIssue.warning(path, rule: invalid.name, field: "trigger.gesture", message)
        }
    }

    /// Enabled rules that duplicate an enabled built-in gesture (docs/09 §4). The full analysis
    /// arrives with `ConflictAnalyzer` in M4.
    static func conflictIssues(_ loaded: LoadedConfig) -> [ConfigIssue] {
        let system = SystemGestureReader.read().filter(\.enabled)
        var issues: [ConfigIssue] = []
        for rule in loaded.config.rules where rule.enabled {
            for gesture in system
            where gesture.fingers == rule.trigger.fingers && matches(gesture, rule.trigger.gesture) {
                let settings = "System Settings ▸ Trackpad"
                issues.append(
                    .warning(
                        loaded.rulePaths[rule.id] ?? "rules", rule: rule.name,
                        "duplicates built-in \"\(gesture.title)\". Turn it off in \(settings)"
                            + (gesture.suppressible ? "" : " (Magic Touch can't suppress it)")))
            }
        }
        return issues
    }

    private static func matches(_ system: SystemGesture, _ gesture: Gesture) -> Bool {
        switch (system.gestureKind, gesture) {
        case ("tap", .tap): true
        case ("swipeVertical", .swipe(let direction)): direction == .up || direction == .down
        case ("swipeHorizontal", .swipe(let direction)): direction == .left || direction == .right
        case ("drag", .swipe), ("drag", .slide): true
        default: false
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
        if json {
            Console.json([
                "summary": true, "valid": errors == 0, "rules": loaded?.totalRules ?? 0, "validRules": valid,
                "errors": errors, "warnings": warnings, "path": url.path,
            ])
        } else {
            let mark = errors == 0 ? "✔" : "✘"
            print(
                "\(mark) \(valid) rule\(valid == 1 ? "" : "s") valid, \(errors) error\(errors == 1 ? "" : "s"), "
                    + "\(warnings) warning\(warnings == 1 ? "" : "s")")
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
            let data = try StarterPack.data(
                system: .init(threeFingerTapLookUp: SystemGestureReader.threeFingerTapLookUp))
            try ConfigStore.atomicWrite(data, to: url)
        } catch {
            throw CommandFailure("could not write \(url.path): \(error)")
        }
        print("✔ wrote the Starter Pack to \(url.path)")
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
