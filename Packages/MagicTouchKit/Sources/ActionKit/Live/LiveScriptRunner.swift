import Foundation
import Synchronization

/// Runs shell commands, AppleScript and Shortcuts (docs/05 §2.7).
///
/// Shell commands and shortcuts run as child processes with a timeout. AppleScript is compiled
/// once per source, cached, and always executed on one serial queue, because `NSAppleScript` is
/// not thread-safe.
public final class LiveScriptRunner: ScriptRunner {
    /// The most output kept from a script.
    public static let outputLimit = 4096

    private let appleScripts: AppleScriptQueue

    /// Creates a runner.
    ///
    /// - Parameter appleScriptOnMainThread: Run AppleScript on the main thread instead of the
    ///   serial queue. Command-line tools need this: without an AppKit run loop, Apple Events that
    ///   a script sends to its own process (`do shell script`) only get their reply on the main
    ///   thread.
    public init(appleScriptOnMainThread: Bool = false) {
        appleScripts = AppleScriptQueue(onMainThread: appleScriptOnMainThread)
    }

    /// Runs `command` with `shell -lc`, killing it after `timeout`.
    public func runShell(_ command: String, shell: String, timeout: Duration, environment: [String: String]) async
        -> ScriptResult
    {
        await Self.runProcess(
            executable: shell, arguments: ["-lc", command], timeout: timeout, environment: environment)
    }

    /// Runs a shortcut with `/usr/bin/shortcuts run`.
    public func runShortcut(_ name: String) async -> ScriptResult {
        await Self.runProcess(
            executable: "/usr/bin/shortcuts", arguments: ["run", name], timeout: .seconds(60), environment: [:])
    }

    /// Runs AppleScript source, compiled once and cached.
    public func runAppleScript(_ source: String) async -> ScriptResult {
        await appleScripts.run(source)
    }

    /// Runs a process, collecting up to 4 KB of combined output and killing it after `timeout`.
    static func runProcess(executable: String, arguments: [String], timeout: Duration, environment: [String: String])
        async -> ScriptResult
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let output = OutputBuffer(limit: outputLimit)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            output.append(handle.availableData)
        }
        let timedOut = Atomic<Bool>(false)
        let box = ProcessBox(process)

        return await withCheckedContinuation { (continuation: CheckedContinuation<ScriptResult, Never>) in
            process.terminationHandler = { finished in
                pipe.fileHandleForReading.readabilityHandler = nil
                output.append(pipe.fileHandleForReading.readDataToEndOfFile())
                continuation.resume(
                    returning: ScriptResult(
                        exitCode: finished.terminationStatus, output: output.text,
                        timedOut: timedOut.load(ordering: .relaxed)))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(
                    returning: ScriptResult(exitCode: -1, errorMessage: "could not start \(executable): \(error)"))
                return
            }
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
                guard box.process.isRunning else { return }
                timedOut.store(true, ordering: .relaxed)
                box.process.terminate()
                let pid = box.process.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                    if box.process.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
    }
}

/// Lets the timeout closure reach the process.
private final class ProcessBox: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }
}

/// Collects process output up to a limit.
private final class OutputBuffer: Sendable {
    private let data = Mutex(Data())
    private let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        data.withLock { buffer in
            let room = limit - buffer.count
            if room > 0 { buffer.append(chunk.prefix(room)) }
        }
    }

    var text: String {
        data.withLock { String(bytes: $0, encoding: .utf8) ?? "" }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Compiles and runs AppleScript on one serial queue, caching compiled scripts by source.
private final class AppleScriptQueue: @unchecked Sendable {
    private let queue: DispatchQueue
    // Only touched on `queue`.
    private var cache: [String: NSAppleScript] = [:]

    init(onMainThread: Bool) {
        queue = onMainThread ? .main : DispatchQueue(label: "com.magictouch.applescript", qos: .userInitiated)
    }

    func run(_ source: String) async -> ScriptResult {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.execute(source))
            }
        }
    }

    private func execute(_ source: String) -> ScriptResult {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let created = NSAppleScript(source: source) else {
                return ScriptResult(exitCode: -1, errorMessage: "could not create the script")
            }
            var error: NSDictionary?
            guard created.compileAndReturnError(&error) else {
                return Self.failure(error, prefix: "compile error")
            }
            cache[source] = created
            script = created
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error != nil { return Self.failure(error, prefix: "error") }
        return ScriptResult(exitCode: 0, output: result.stringValue ?? "")
    }

    private static func failure(_ error: NSDictionary?, prefix: String) -> ScriptResult {
        let number = (error?[NSAppleScript.errorNumber] as? Int) ?? -1
        var message = (error?[NSAppleScript.errorMessage] as? String) ?? "unknown error"
        if number == -1743 {
            message += " — allow Magic Touch in System Settings ▸ Privacy & Security ▸ Automation"
        }
        return ScriptResult(exitCode: Int32(clamping: number), errorMessage: "\(prefix) \(number): \(message)")
    }
}
