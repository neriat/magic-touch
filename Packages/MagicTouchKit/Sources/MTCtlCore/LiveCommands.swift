import ActionKit
import ApplicationServices
import Dispatch
import Foundation
import MTSBridge
import MagicTouchRuntime
import Synchronization
import SystemIntegration
import TouchCore

/// Waits for Ctrl-C or `seconds` (forever when `nil`).
@MainActor
func waitForInterrupt(seconds: Double?) async {
    let fired = Atomic<Bool>(false)
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let resume: @Sendable () -> Void = {
            if !fired.exchange(true, ordering: .relaxed) { continuation.resume() }
        }
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { resume() }
        source.resume()
        InterruptHolder.source = source
        if let seconds { DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { resume() } }
    }
    InterruptHolder.source?.cancel()
    InterruptHolder.source = nil
    signal(SIGINT, SIG_DFL)
}

@MainActor
private enum InterruptHolder {
    static var source: (any DispatchSourceSignal)?
}

/// `mtctl listen` (docs/13 §2): the live trackpad through the engine, printed as it happens.
enum ListenCommand {
    // swiftlint:disable function_body_length
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["execute", "force", "raw", "json"], options: ["config", "duration"], maxPositionals: 0)
        let execute = parsed.has("execute")
        if execute {
            if !AXIsProcessTrusted() { throw CommandFailure(TerminalApp.accessibilityHint(), code: .missingPermission) }
            if !parsed.has("force"), let status = try? RuntimeStatus.read(), status.isProcessAlive, status.enabled,
                !status.paused
            {
                throw CommandFailure(
                    "the Magic Touch app is running and enabled, so --execute would run every action twice. "
                        + "Disable or quit the app, or pass --force")
            }
        }
        let duration = try parsed.value("duration").map { (text: String) throws(CommandFailure) in
            try ParsedArguments.duration(text)
        }
        let url = configURL(parsed.value("config"))
        let json = parsed.has("json")
        var options = MagicTouchRuntime.Options(
            configURL: url, source: .live, execute: execute, watchConfig: true, emitsEngineOutputs: true)
        options.listensForPresses = true
        let runtime = MagicTouchRuntime(options: options, services: .live(commandLine: true))
        let printer = SessionPrinter(json: json, executing: execute) { runtime.ruleSet.zones }
        await runtime.start()
        runtime.onEvent = { printer.handle($0) }
        try? await Task.sleep(for: .milliseconds(300))
        if case .unavailable(let reason) = runtime.touchSource?.status {
            runtime.stop()
            throw CommandFailure("touch input unavailable: \(reason)", code: .touchUnavailable)
        }
        var rawTask: Task<Void, Never>?
        if parsed.has("raw"), let hub = runtime.touchSource?.hub {
            let frames = hub.frames()
            rawTask = Task {
                for await frame in frames {
                    if json {
                        if let line = try? MTRecWriter.jsonLine(for: frame) { print(line) }
                    } else {
                        print(DumpCommand.describe(frame))
                    }
                }
            }
        }
        let devices = runtime.touchSource?.devices.count ?? 0
        if !json && runtime.pressMonitor?.isRunning != true {
            Console.error(
                "# Physical clicks are not seen (click gestures can't fire): the terminal needs Accessibility.")
        }
        if !json {
            print(
                "listening on \(devices) device(s) with \(runtime.ruleSet.rules.count) rule(s)"
                    + "\(execute ? " — actions run" : " — dry run (use --execute to run actions)"); Ctrl-C to stop")
        }
        await waitForInterrupt(seconds: duration)
        rawTask?.cancel()
        runtime.stop()
        return .success
    }
    // swiftlint:enable function_body_length
}

/// `mtctl watch-events` (docs/13 §2): prints the events Magic Touch posts. With `--swallow`, an
/// active tap drops them, so they are observed but never reach an app (used by `scripts/e2e.sh`).
enum WatchEventsCommand {
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["all", "swallow", "json"], options: ["for"], maxPositionals: 0)
        guard AXIsProcessTrusted() else {
            throw CommandFailure(
                TerminalApp.accessibilityHint() + " (the event tap needs it)", code: .missingPermission)
        }
        let seconds = try parsed.value("for").map { (text: String) throws(CommandFailure) in
            try ParsedArguments.duration(text)
        }
        let json = parsed.has("json")
        let printEvent: @Sendable (ObservedEvent) -> Void = { event in
            if json { Console.json(encodable: event) } else { print(event.line) }
        }
        let watcher = EventTapWatcher(
            marker: MagicTouchMarker, testMarker: MagicTouchTestMarker, all: parsed.has("all"),
            swallow: parsed.has("swallow"), handler: printEvent)
        do {
            try watcher.start()
        } catch {
            throw CommandFailure(String(describing: error), code: .missingPermission)
        }
        if json {
            Console.json(["event": "watching", "swallow": parsed.has("swallow"), "all": parsed.has("all")])
        } else {
            let mode = parsed.has("swallow") ? "swallowing" : "watching"
            let length = seconds.map { "for \($0) s" } ?? "until Ctrl-C"
            print("# \(mode) \(parsed.has("all") ? "all input events" : "Magic Touch events (MTCH marker)") \(length)")
        }
        await waitForInterrupt(seconds: seconds)
        watcher.stop()
        return .success
    }
}
