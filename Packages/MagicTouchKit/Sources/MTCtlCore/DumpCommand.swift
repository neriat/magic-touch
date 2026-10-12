import Foundation
import MTSBridge
import Synchronization
import TouchCore

/// `mtctl dump` (docs/03 §6): the M1 `mtdump` tool, moved here unchanged. Streams raw frames
/// and records `.mtrec` files.
enum DumpCommand {
    // swiftlint:disable cyclomatic_complexity function_body_length
    @MainActor
    static func run(_ arguments: [String]) async throws(CommandFailure) -> ExitCode {
        let parsed = try ParsedArguments.parse(
            arguments, flags: ["json", "list"], options: ["device", "record", "duration"], maxPositionals: 0)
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
        let sink = try makeSink(json: parsed.has("json"), recordPath: parsed.value("record"), device: first)
        for device in selected { bridge.start(device, sink: sink) }
        let stopHint = duration.map { "stopping after \($0) s" } ?? "Ctrl-C to stop"
        Console.error("# Streaming frames. Touch the trackpad; \(stopHint).")
        await waitForInterrupt(seconds: duration)
        bridge.stopAll()
        sink.finish()
        Console.error("# \(sink.frames.load(ordering: .relaxed)) frame(s)")
        return .success
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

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

/// Prints and optionally records every frame. Runs on the MultitouchSupport thread.
final class DumpSink: FrameSink {
    let json: Bool
    let writer: Mutex<MTRecWriter?>
    let frames = Atomic<Int>(0)

    init(json: Bool, writer: sending MTRecWriter?) {
        self.json = json
        self.writer = Mutex(writer)
    }

    func receive(_ frame: TouchFrame) {
        frames.add(1, ordering: .relaxed)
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
