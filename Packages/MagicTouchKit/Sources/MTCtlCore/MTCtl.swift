import ActionKit
import Foundation

/// The `mtctl` command-line tool (docs/13). It prints to standard output; this is one of the
/// two places in the project where `print` is allowed.
public enum MTCtl {
    /// The tool's version.
    public static let version = "1.1.0"

    /// The usage text.
    public static let usage = """
        usage: mtctl <command> [options]

        Commands:
          validate [path] [--json]                 check a config file (default: the app's config.json)
          init [--force] [--config path]           write the Starter Pack config
          run-action '<json>' | --rule NAME        run one action now [--config path] [--delay 2s] [--json]
          simulate "<gesture>" [options]           synthesize a gesture and run it through the engine
              --at x,y  --zone NAME  --config PATH  --frontmost BUNDLE_ID  --jitter 0.003
              --stagger 30ms  --device builtIn16|builtIn14|magicTrackpad  --hold 500ms  --execute  --json
              --via-app   (Debug app only) play it through the running app's engine; tests its event tap
          replay <file.mtrec> [--execute] [--speed 1.0] [--config path] [--json]
          listen [--execute] [--force] [--raw] [--duration 10] [--json]
                                                   run the live trackpad through the engine
          doctor [--json]                          check permissions, devices, config and the app
          watch-events [--for 5s] [--all] [--swallow] [--json]
                                                   print the events Magic Touch posts; --swallow drops them
          dump [--device N] [--json] [--record out.mtrec] [--duration 10] [--list]
                                                   stream raw touch frames
              --legacy-stop   (Debug builds only) DANGEROUS: repro of the pre-1.0.1 MTDeviceStop bug
          probe window|frontmost|running|quit|scroll …
                                                   effect probes for scripts/e2e.sh
          bench [--rules 50] [--frames 20000] [--json]
                                                   time the hot paths against the docs/11 §6 budgets
          version                                  print the version

        Gestures: "3-finger tap", "2-finger double-tap", "1-finger long-press", "4-finger swipe up",
        "4-finger swipe up-left", "2-finger edge-swipe from right going left", "2-finger slide up 25%",
        "2-finger pinch in", "pinch out", "2-finger rotate cw 45", "tip-tap left", "3-finger tip-tap right".

        Exit codes: 0 ok · 1 command error · 2 config invalid · 3 no rule fired · 4 permission missing ·
        5 touch input unavailable.
        """

    // swiftlint:disable cyclomatic_complexity
    /// Runs mtctl with `arguments` (without the program name) and returns the exit code.
    @MainActor
    public static func run(_ arguments: [String]) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let command = arguments.first else {
            Console.error(usage)
            return ExitCode.commandError.rawValue
        }
        let rest = Array(arguments.dropFirst())
        do {
            let code: ExitCode
            switch command {
            case "validate": code = try await ValidateCommand.run(rest)
            case "init": code = try InitCommand.run(rest)
            case "run-action": code = try await RunActionCommand.run(rest)
            case "simulate": code = try await SimulateCommand.run(rest)
            case "replay": code = try await ReplayCommand.run(rest)
            case "listen": code = try await ListenCommand.run(rest)
            case "doctor": code = try await DoctorCommand.run(rest)
            case "watch-events": code = try await WatchEventsCommand.run(rest)
            case "dump": code = try await DumpCommand.run(rest)
            case "probe": code = try await ProbeCommand.run(rest)
            case "bench": code = try await BenchCommand.run(rest)
            case "version", "--version":
                print("mtctl \(version)")
                code = .success
            case "help", "-h", "--help":
                print(usage)
                code = .success
            default:
                throw CommandFailure("unknown command \"\(command)\"\n\n\(usage)")
            }
            await CGEventPoster.waitForDelivery()
            return code.rawValue
        } catch let failure as CommandFailure {
            Console.error("mtctl \(command): \(failure.description)")
            return failure.code.rawValue
        } catch {
            Console.error("mtctl \(command): \(error)")
            return ExitCode.commandError.rawValue
        }
    }
    // swiftlint:enable cyclomatic_complexity
}

/// Output helpers.
enum Console {
    /// Prints to standard error.
    static func error(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    /// Prints one JSON object as a line.
    static func json(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return }
        print((String(bytes: data, encoding: .utf8) ?? ""))
    }

    /// Prints an `Encodable` value as a JSON line.
    static func json(encodable value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        print((String(bytes: data, encoding: .utf8) ?? ""))
    }
}
