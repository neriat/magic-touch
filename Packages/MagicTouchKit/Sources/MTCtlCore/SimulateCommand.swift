import ApplicationServices
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import MagicTouchRuntime
import TouchCore
import TouchScript

/// `mtctl simulate "<gesture>"` (docs/13 §2): synthetic frames through the real engine and,
/// with `--execute`, the real actions.
enum SimulateCommand {
    /// Parsed simulate options.
    struct Options: Equatable {
        var phrase: GesturePhrase
        var start: (Double, Double)?
        var zone: String?
        var configPath: String?
        var frontmost: String?
        var jitter: Double = 0
        var staggerMs: Double = 0
        var device: TouchScript.Device = .builtIn16
        var holdMs: Double = 0
        /// How long a click keeps the pad pressed (`--press`); `nil` for the default.
        var pressMs: Double?
        var execute = false
        var json = false
        var viaApp = false

        static func == (lhs: Options, rhs: Options) -> Bool {
            lhs.phrase == rhs.phrase && lhs.start?.0 == rhs.start?.0 && lhs.start?.1 == rhs.start?.1
                && lhs.zone == rhs.zone && lhs.configPath == rhs.configPath && lhs.frontmost == rhs.frontmost
                && lhs.jitter == rhs.jitter && lhs.staggerMs == rhs.staggerMs && lhs.device == rhs.device
                && lhs.execute == rhs.execute && lhs.json == rhs.json && lhs.holdMs == rhs.holdMs
                && lhs.pressMs == rhs.pressMs && lhs.viaApp == rhs.viaApp
        }
    }

    /// Parses the simulate arguments.
    static func parse(_ arguments: [String]) throws(CommandFailure) -> Options {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["execute", "json", "via-app"],
            options: ["at", "zone", "config", "frontmost", "jitter", "stagger", "device", "hold", "press"],
            maxPositionals: 1)
        guard let text = parsed.positionals.first else {
            throw CommandFailure("pass a gesture, such as mtctl simulate \"3-finger tap\"")
        }
        let phrase: GesturePhrase
        do {
            phrase = try GesturePhrase(parsing: text)
        } catch {
            throw CommandFailure("cannot parse \"\(text)\": \(error.description)")
        }
        var options = Options(phrase: phrase)
        if let at = parsed.value("at") { options.start = try ParsedArguments.point(at) }
        options.zone = parsed.value("zone")
        if options.start != nil && options.zone != nil { throw CommandFailure("pass --at or --zone, not both") }
        options.configPath = parsed.value("config")
        options.frontmost = parsed.value("frontmost")
        if let jitter = parsed.value("jitter") {
            guard let value = Double(jitter), (0...0.05).contains(value) else {
                throw CommandFailure("--jitter must be a number in 0…0.05")
            }
            options.jitter = value
        }
        if let stagger = parsed.value("stagger") { options.staggerMs = try ParsedArguments.duration(stagger) * 1000 }
        if let device = parsed.value("device") { options.device = try parseDevice(device) }
        if let hold = parsed.value("hold") { options.holdMs = try ParsedArguments.duration(hold) * 1000 }
        options.pressMs = try pressMs(parsed.value("press"), for: phrase)
        options.viaApp = parsed.has("via-app")
        options.execute = parsed.has("execute")
        if options.viaApp && options.execute {
            throw CommandFailure("--via-app always runs in dry run (it tests the app's event tap); drop --execute")
        }
        options.json = parsed.has("json")
        return options
    }

    /// `--press`: how long a click keeps the pad pressed. Only click gestures take it.
    static func pressMs(_ text: String?, for phrase: GesturePhrase) throws(CommandFailure) -> Double? {
        guard let text else { return nil }
        switch phrase.motion {
        case .click, .doubleClick, .longClick: return try ParsedArguments.duration(text) * 1000
        default: throw CommandFailure("--press is for click gestures (click, double click, long click)")
        }
    }

    static func parseDevice(_ name: String) throws(CommandFailure) -> TouchScript.Device {
        switch name.lowercased() {
        case "builtin16", "built-in-16", "16": .builtIn16
        case "builtin14", "built-in-14", "14": .builtIn14
        case "magictrackpad", "magic-trackpad", "external": .magicTrackpad
        default: throw CommandFailure("unknown --device \(name) (use builtIn16, builtIn14 or magicTrackpad)")
        }
    }

    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let options = try parse(arguments)
        if options.execute && !AXIsProcessTrusted() {
            throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission)
        }
        let url = configURL(options.configPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CommandFailure("\(url.path) does not exist (create it with mtctl init)")
        }
        let runtime = MagicTouchRuntime(
            options: .init(
                configURL: url, source: .manual, execute: options.execute, frontmostOverride: options.frontmost,
                emitsEngineOutputs: true), services: .live(commandLine: true))
        let printer = SessionPrinter(json: options.json, executing: options.execute) { runtime.ruleSet.zones }
        await runtime.start()
        if runtime.snapshot == nil {
            throw CommandFailure(
                "\(url.path): \(runtime.configError?.description ?? "could not load")", code: .configInvalid)
        }
        let start = try startPoint(options, zones: runtime.ruleSet.zones)
        if options.viaApp {
            runtime.stop()
            return try await ViaApp.run(options, start: start, configURL: url)
        }
        await runtime.setDeviceTraits([1: options.device.traits])
        let script = options.phrase.script(
            start: start,
            options: .init(
                jitter: options.jitter, staggerMs: options.staggerMs, device: options.device, holdMs: options.holdMs,
                pressMs: options.pressMs))
        let profiles = runtime.profileActivity
        if options.json {
            var object: [String: Any] = [
                "event": "simulate", "gesture": options.phrase.summary, "start": [start.0, start.1],
                "frames": script.frames().count, "execute": options.execute, "config": url.path,
                "frontmost": profiles.app ?? "", "profiles": profiles.active,
            ]
            if let disabledBy = profiles.disabledBy { object["disabledBy"] = disabledBy }
            Console.json(object)
        } else {
            let place = options.zone.map { " in \($0)" } ?? ""
            print(
                "simulating \"\(options.phrase.summary)\"\(place) at (\(format(start.0)), \(format(start.1))), "
                    + "\(script.frames().count) frames, config \(url.path)\(options.execute ? "" : " — dry run")")
            print("frontmost \(profiles.app ?? "unknown"), profiles: \(profiles.summary)")
        }
        runtime.onEvent = { printer.handle($0) }
        await runtime.play(inputs: script.inputs())
        printer.printSummary()
        runtime.stop()
        return printer.fired > 0 ? .success : .nothingFired
    }

    /// The start centroid: `--at`, the centre of `--zone`, or the pad centre.
    static func startPoint(_ options: Options, zones: [Zone]) throws(CommandFailure) -> (Double, Double) {
        if let start = options.start { return start }
        guard let name = options.zone else { return (0.5, 0.5) }
        let lowered = name.lowercased()
        let rect: NormRect
        if let zone = zones.first(where: { $0.name.lowercased() == lowered }) {
            rect = zone.rect
        } else if let preset = ZonePreset.allCases.first(where: {
            $0.rawValue.lowercased() == lowered || $0.defaultName.lowercased() == lowered
        }) {
            rect = preset.rect
        } else {
            let names = zones.map(\.name).joined(separator: ", ")
            throw CommandFailure("no zone named \"\(name)\" (zones: \(names.isEmpty ? "none" : names))")
        }
        return (rect.x + rect.width / 2, rect.y + rect.height / 2)
    }

    private static func format(_ value: Double) -> String { String(format: "%.2f", value) }
}

/// `mtctl replay <file.mtrec>` (docs/13 §2).
enum ReplayCommand {
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["execute", "json"], options: ["speed", "config", "frontmost"], maxPositionals: 1)
        guard let path = parsed.positionals.first else { throw CommandFailure("pass a .mtrec file") }
        let execute = parsed.has("execute")
        if execute && !AXIsProcessTrusted() {
            throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission)
        }
        var speed = 1.0
        if let text = parsed.value("speed") {
            guard let value = Double(text), value >= 0 else {
                throw CommandFailure("--speed must be ≥ 0 (0 = instant)")
            }
            speed = value
        }
        let recording: MTRecording
        do {
            recording = try MTRecReader.read(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        } catch {
            throw CommandFailure("cannot read \(path): \(error)")
        }
        let url = configURL(parsed.value("config"))
        let runtime = MagicTouchRuntime(
            options: .init(
                configURL: url, source: .manual, execute: execute, frontmostOverride: parsed.value("frontmost"),
                emitsEngineOutputs: true), services: .live(commandLine: true))
        let json = parsed.has("json")
        let printer = SessionPrinter(json: json, executing: execute) { runtime.ruleSet.zones }
        await runtime.start()
        if runtime.snapshot == nil {
            throw CommandFailure(
                "\(url.path): \(runtime.configError?.description ?? "could not load")", code: .configInvalid)
        }
        let device = recording.header.device
        let aspect = device.sizeMM.map { $0.y > 0 ? $0.x / $0.y : DeviceInfo.fallbackAspectRatio }
        var traits: [UInt64: DeviceTraits] = [:]
        for id in Set(recording.frames.map(\.deviceID)) {
            traits[id] = DeviceTraits(aspectRatio: aspect ?? DeviceInfo.fallbackAspectRatio, isBuiltIn: device.builtIn)
        }
        await runtime.setDeviceTraits(traits)
        if json {
            Console.json(["event": "replay", "file": path, "frames": recording.frames.count, "execute": execute])
        } else {
            print(
                "replaying \(path): \(recording.frames.count) frames, \(String(format: "%.1f", recording.duration)) s")
        }
        runtime.onEvent = { printer.handle($0) }
        await runtime.play(inputs: recording.inputs, speed: speed)
        printer.printSummary()
        runtime.stop()
        return printer.fired > 0 ? .success : .nothingFired
    }
}
