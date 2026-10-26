import ActionKit
import ApplicationServices
import Foundation
import MTSBridge
import Synchronization
import SystemIntegration
import TouchCore

/// `mtctl dump` (docs/03 §6): the M1 `mtdump` tool, moved here unchanged. Streams raw frames
/// and records `.mtrec` files.
enum DumpCommand {
    // swiftlint:disable cyclomatic_complexity function_body_length
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: dumpFlags, options: ["device", "record", "duration"], maxPositionals: 0)
        var wantedDevice: UInt64?
        if let text = parsed.value("device") {
            guard let number = UInt64(text) else { throw CommandFailure("--device needs a number") }
            wantedDevice = number
        }
        var duration: Double?
        if let text = parsed.value("duration") {
            guard let seconds = Double(text), seconds > 0 else {
                throw CommandFailure("--duration needs a positive number of seconds")
            }
            duration = seconds
        }
        let bridge = MultitouchBridge.shared
        do {
            try bridge.load()
        } catch {
            throw CommandFailure("\(error)", code: .touchUnavailable)
        }
        let layout =
            "MTTouch \(MTSBridgeModule.mtTouchSize) bytes, header layout v\(MTSBridgeModule.headerLayoutVersion)"
        Console.error("# MultitouchSupport loaded (\(layout))")
        let allDevices = bridge.devices()
        Console.error("# \(allDevices.count) device(s):")
        for (index, device) in allDevices.enumerated() {
            let size =
                device.surfaceSizeMM.map { "\(format($0.x, digits: 1)) x \(format($0.y, digits: 1)) mm" }
                ?? "size unknown"
            Console.error(
                "#   [\(index)] id=\(device.id) \(device.isBuiltIn ? "built-in" : "external") "
                    + "family=\(device.familyID) \(size)"
            )
        }
        if parsed.has("list") { return .success }
        var selected = allDevices
        if let wanted = wantedDevice {
            selected =
                wanted < UInt64(allDevices.count) ? [allDevices[Int(wanted)]] : allDevices.filter { $0.id == wanted }
            if selected.isEmpty { throw CommandFailure("no device \(wanted)") }
        }
        guard let first = selected.first else {
            Console.error("# No multitouch device found.")
            return .touchUnavailable
        }
        let legacyStop = parsed.has(legacyStopFlag)
        if legacyStop {
            guard await confirmLegacyStop() else { return .commandError }
        }
        let sink = try makeSink(json: parsed.has("json"), recordPath: parsed.value("record"), device: first)
        // Physical presses (click gestures, docs/04 §14) come from a listen-only tap.
        let presses = PressMonitor(cell: ButtonActivityCell(), marker: MagicTouchMarker)
        if AXIsProcessTrusted() && presses.start() {
            sink.watch(presses.cell)
        } else {
            Console.error("# Presses (physical clicks) are not shown: the terminal needs Accessibility.")
        }
        // Registers the frame callback; the device is started at most once per process and never
        // stopped (docs/03 §5.1).
        for device in selected {
            if legacyStop { legacyAttach(bridge, device, sink: sink) } else { bridge.attach(device, sink: sink) }
        }
        let stopHint = duration.map { "stopping after \($0) s" } ?? "Ctrl-C to stop"
        Console.error("# Streaming frames. Touch the trackpad; \(stopHint).")
        await waitForInterrupt(seconds: duration)
        if legacyStop { legacyDetachAndStop(bridge) } else { bridge.detachAll() }
        presses.stop()
        sink.finish()
        Console.error("# \(sink.frames.load(ordering: .relaxed)) frame(s)")
        return .success
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    /// The DANGEROUS repro switch that restores the pre-1.0.1 start/stop behaviour.
    static let legacyStopFlag = "legacy-stop"

    /// The flags `dump` accepts. `--legacy-stop` exists only in DEBUG builds.
    static var dumpFlags: Set<String> {
        #if DEBUG
            ["json", "list", legacyStopFlag]
        #else
            ["json", "list"]
        #endif
    }

    /// Prints the warning for `--legacy-stop` and gives five seconds to cancel with Ctrl-C.
    @MainActor
    private static func confirmLegacyStop() async -> Bool {
        let banner = """
            # ⚠️  DANGEROUS: --legacy-stop reproduces the behaviour of Magic Touch builds before 1.0.1:
            #     MTDeviceStart on every run and MTDeviceStop at the end. This is the suspected cause of a
            #     trackpad losing ALL system gestures (Mission Control, Spaces, pinch zoom…) until a
            #     restart or sleep/wake. Only use it on a device you are willing to reset that way.
            # Starting in 5 s — press Ctrl-C now to cancel.
            """
        Console.error(banner)
        let cancelled = Atomic<Bool>(false)
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { cancelled.store(true, ordering: .relaxed) }
        source.resume()
        for _ in 0..<50 where !cancelled.load(ordering: .relaxed) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        source.cancel()
        signal(SIGINT, SIG_DFL)
        if cancelled.load(ordering: .relaxed) {
            Console.error("# Cancelled; no device was touched.")
            return false
        }
        return true
    }

    private static func legacyAttach(_ bridge: MultitouchBridge, _ device: MTDevice, sink: DumpSink) {
        #if DEBUG
            bridge.legacyAttachDANGEROUS(device, sink: sink)
        #endif
    }

    private static func legacyDetachAndStop(_ bridge: MultitouchBridge) {
        #if DEBUG
            Console.error("# LEGACY: calling MTDeviceStop on every attached device")
            bridge.legacyDetachAllAndStopDANGEROUS()
        #endif
    }

    private static func makeSink(json: Bool, recordPath: String?, device: MTDevice) throws(CommandFailure) -> DumpSink {
        guard let path = recordPath else { return DumpSink(json: json, writer: nil) }
        let header = MTRecHeader(
            app: "mtctl dump",
            device: MTRecDevice(id: device.id, builtIn: device.isBuiltIn, sizeMM: device.surfaceSizeMM))
        do {
            let writer = try MTRecWriter(url: URL(fileURLWithPath: path), header: header)
            Console.error("# Recording to \(path)")
            return DumpSink(json: json, writer: writer)
        } catch {
            throw CommandFailure("cannot create \(path): \(error)")
        }
    }

    static func format(_ value: Float, digits: Int = 3) -> String {
        String(format: "%.\(digits)f", value)
    }

    /// One frame as a line.
    static func describe(_ frame: TouchFrame) -> String {
        var line = "t=\(String(format: "%.4f", frame.timestamp)) dev=\(frame.deviceID) n=\(frame.touches.count)"
        for touch in frame.touches {
            line += " [#\(touch.id) \(touch.phase.rawValue)"
            line += " (\(format(touch.position.x)),\(format(touch.position.y)))"
            line += " v=(\(format(touch.velocity.x, digits: 2)),\(format(touch.velocity.y, digits: 2)))"
            line += " s=\(format(touch.size, digits: 2))]"
        }
        return line
    }
}

/// Prints and optionally records every frame, and the presses seen since the previous frame.
/// Runs on the MultitouchSupport thread.
final class DumpSink: FrameSink {
    let json: Bool
    let writer: Mutex<MTRecWriter?>
    let frames = Atomic<Int>(0)
    private let presses = Mutex<ButtonActivityReader?>(nil)

    /// Prints and records the presses written into `cell`.
    func watch(_ cell: ButtonActivityCell) {
        presses.withLock { $0 = ButtonActivityReader(cell: cell) }
    }

    init(json: Bool, writer: sending MTRecWriter?) {
        self.json = json
        self.writer = Mutex(writer)
    }

    func receive(_ frame: TouchFrame) {
        frames.add(1, ordering: .relaxed)
        // Press times are uptime seconds; put them in the frame timebase.
        let offset = frame.timestamp - KeyActivityCell.uptimeNow()
        let buttons = presses.withLock { reader in
            reader?.drain().map { ButtonEvent(timestamp: $0.timestamp + offset, phase: $0.phase, button: $0.button) }
                ?? []
        }
        for button in buttons {
            if json {
                Console.json([
                    "type": "button", "t": button.timestamp, "phase": button.phase.rawValue,
                    "button": button.button.rawValue,
                ])
            } else {
                let what = button.phase == .down ? "PRESS" : "RELEASE"
                print("t=\(String(format: "%.4f", button.timestamp)) \(what) \(button.button.rawValue)")
            }
            writer.withLock { writer in
                do {
                    try writer?.append(button)
                } catch {
                    Console.error("mtctl dump: recording failed: \(error)")
                    writer = nil
                }
            }
        }
        if json {
            if let line = try? MTRecWriter.jsonLine(for: frame) { print(line) }
        } else {
            print(DumpCommand.describe(frame))
        }
        writer.withLock { writer in
            do {
                try writer?.append(frame)
            } catch {
                Console.error("mtctl dump: recording failed: \(error)")
                writer = nil
            }
        }
    }

    func finish() {
        writer.withLock { writer in
            do {
                try writer?.finish()
            } catch {
                Console.error("mtctl dump: could not finish the recording: \(error)")
            }
            writer = nil
        }
    }
}
