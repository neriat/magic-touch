import Foundation

/// mtctl exit codes (docs/13 §4).
public enum ExitCode: Int32, Sendable {
    /// Success. For simulate and replay, at least one rule fired.
    case success = 0
    /// Bad arguments, file not found, or the action failed.
    case commandError = 1
    /// The config is invalid or could not be loaded.
    case configInvalid = 2
    /// simulate/replay: no rule fired.
    case nothingFired = 3
    /// A permission needed for `--execute` or `watch-events` is missing.
    case missingPermission = 4
    /// Touch input is unavailable.
    case touchUnavailable = 5
}

/// An error that ends the command with a message and an exit code.
public struct CommandFailure: Error, CustomStringConvertible, Equatable {
    /// The message, printed to standard error.
    public let description: String
    /// The exit code.
    public let code: ExitCode

    /// Creates a failure.
    public init(_ description: String, code: ExitCode = .commandError) {
        self.description = description
        self.code = code
    }
}

/// Parsed command-line arguments: positionals, boolean flags and options with values.
public struct ParsedArguments: Equatable, Sendable {
    /// The arguments that are not flags or option values, in order.
    public var positionals: [String] = []
    /// The boolean flags given, such as `--json`.
    public var flags: Set<String> = []
    /// The options given with their values, such as `--zone "Left Edge"`.
    public var options: [String: String] = [:]

    /// Whether `flag` was given.
    public func has(_ flag: String) -> Bool { flags.contains(flag) }

    /// The value of `option`.
    public func value(_ option: String) -> String? { options[option] }

    /// Parses `arguments`.
    ///
    /// - Parameters:
    ///   - flags: The boolean flags the command accepts (without `--`).
    ///   - options: The options that take a value. Both `--name value` and `--name=value` work.
    ///   - maxPositionals: How many positionals are allowed.
    public static func parse(
        _ arguments: [String], flags: Set<String>, options: Set<String>, maxPositionals: Int
    ) throws(CommandFailure) -> ParsedArguments {
        var parsed = ParsedArguments()
        var index = 0
        var onlyPositionals = false
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if onlyPositionals || !argument.hasPrefix("--") || argument == "--" {
                if argument == "--" && !onlyPositionals {
                    onlyPositionals = true
                    continue
                }
                parsed.positionals.append(argument)
                continue
            }
            var name = String(argument.dropFirst(2))
            var inlineValue: String?
            if let equals = name.firstIndex(of: "=") {
                inlineValue = String(name[name.index(after: equals)...])
                name = String(name[..<equals])
            }
            if flags.contains(name) {
                guard inlineValue == nil else { throw CommandFailure("--\(name) does not take a value") }
                parsed.flags.insert(name)
            } else if options.contains(name) {
                if let inlineValue {
                    parsed.options[name] = inlineValue
                } else {
                    guard index < arguments.count else { throw CommandFailure("--\(name) needs a value") }
                    parsed.options[name] = arguments[index]
                    index += 1
                }
            } else {
                throw CommandFailure("unknown option --\(name)")
            }
        }
        if parsed.positionals.count > maxPositionals {
            let extra = parsed.positionals.dropFirst(maxPositionals).joined(separator: " ")
            throw CommandFailure("unexpected argument(s): \(extra)")
        }
        return parsed
    }

    /// Parses a duration such as `2s`, `500ms`, `1.5` (seconds) or `1m`.
    public static func duration(_ text: String) throws(CommandFailure) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        let units: [(String, Double)] = [("ms", 0.001), ("s", 1), ("m", 60)]
        for (suffix, scale) in units where trimmed.hasSuffix(suffix) {
            if let value = Double(trimmed.dropLast(suffix.count)), value >= 0 { return value * scale }
            throw CommandFailure("invalid duration \"\(text)\"")
        }
        guard let value = Double(trimmed), value >= 0 else { throw CommandFailure("invalid duration \"\(text)\"") }
        return value
    }

    /// Parses a normalized point such as `0.5,0.3`.
    public static func point(_ text: String) throws(CommandFailure) -> (Double, Double) {
        let parts = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let x = parts[0], let y = parts[1], (0...1).contains(x), (0...1).contains(y) else {
            throw CommandFailure("--at needs x,y with both in 0…1, such as 0.5,0.3")
        }
        return (x, y)
    }
}
