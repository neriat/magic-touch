import Dispatch
import Foundation
import MTSBridge
import Synchronization
import TouchCore

// mtdump streams raw touch frames to the terminal and records `.mtrec` files (docs/03 §6).
// It is the one place in the project where `print` is allowed.
//
//   swift run mtdump [--device N] [--json] [--record out.mtrec] [--duration 10]

let usage = """
    usage: mtdump [--device N] [--json] [--record out.mtrec] [--duration SECONDS] [--list]

      --device N        only this device: an index from the list (0, 1, …) or a device ID
      --json            print each frame as a JSON line (the .mtrec frame format)
      --record PATH     also write the frames to a .mtrec recording (gzip JSON Lines)
      --duration S      stop after S seconds (default: run until Ctrl-C)
      --list            list the devices and exit
    """

struct Options {
    var device: UInt64?
    var json = false
    var recordPath: String?
    var duration: Double?
    var listOnly = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("mtdump: \(message)\n".utf8))
    exit(2)
}

func info(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
}

func value(after flag: String, from iterator: inout IndexingIterator<[String]>) -> String {
    guard let value = iterator.next() else { fail("\(flag) needs a value") }
    return value
}

func parseOptions(_ arguments: [String]) -> Options {
    var options = Options()
    var iterator = arguments.makeIterator()
    while let argument = iterator.next() {
        switch argument {
        case "--device":
            guard let number = UInt64(value(after: argument, from: &iterator)) else { fail("--device needs a number") }
            options.device = number
        case "--json":
            options.json = true
        case "--record":
            options.recordPath = value(after: argument, from: &iterator)
        case "--duration":
            guard let seconds = Double(value(after: argument, from: &iterator)), seconds > 0 else {
                fail("--duration needs a positive number of seconds")
            }
            options.duration = seconds
        case "--list":
            options.listOnly = true
        case "-h", "--help":
            print(usage)
            exit(0)
        default:
            fail("unknown argument \(argument)\n\(usage)")
        }
    }
    return options
}

func format(_ value: Float, digits: Int = 3) -> String {
    String(format: "%.\(digits)f", value)
}

func describe(_ frame: TouchFrame) -> String {
    var line = "t=\(String(format: "%.4f", frame.timestamp)) dev=\(frame.deviceID) n=\(frame.touches.count)"
    for touch in frame.touches {
        line += " [#\(touch.id) \(touch.phase.rawValue)"
        line += " (\(format(touch.position.x)),\(format(touch.position.y)))"
        line += " v=(\(format(touch.velocity.x, digits: 2)),\(format(touch.velocity.y, digits: 2)))"
        line += " s=\(format(touch.size, digits: 2))]"
    }
    return line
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
            print(describe(frame))
        }
        writer.withLock { writer in
            do {
                try writer?.append(frame)
            } catch {
                info("mtdump: recording failed: \(error)")
                writer = nil
            }
        }
    }

    func finish() {
        writer.withLock { writer in
            do {
                try writer?.finish()
            } catch {
                info("mtdump: could not finish the recording: \(error)")
            }
            writer = nil
        }
    }
}

let options = parseOptions(Array(CommandLine.arguments.dropFirst()))
let bridge = MultitouchBridge.shared
do {
    try bridge.load()
} catch {
    fail("\(error)")
}
let layout = "MTTouch \(MTSBridgeModule.mtTouchSize) bytes, header layout v\(MTSBridgeModule.headerLayoutVersion)"
info("# MultitouchSupport loaded (\(layout))")

let allDevices = bridge.devices()
info("# \(allDevices.count) device(s):")
for (index, device) in allDevices.enumerated() {
    let size =
        device.surfaceSizeMM.map { "\(format($0.x, digits: 1)) x \(format($0.y, digits: 1)) mm" } ?? "size unknown"
    info(
        "#   [\(index)] id=\(device.id) \(device.isBuiltIn ? "built-in" : "external") family=\(device.familyID) \(size)"
    )
}
if options.listOnly { exit(0) }

var selected = allDevices
if let wanted = options.device {
    if wanted < UInt64(allDevices.count) {
        selected = [allDevices[Int(wanted)]]
    } else {
        selected = allDevices.filter { $0.id == wanted }
    }
    if selected.isEmpty { fail("no device \(wanted)") }
}
if selected.isEmpty {
    info("# No multitouch device found.")
    exit(0)
}

func makeSink(options: Options, device: MTDevice) -> DumpSink {
    guard let path = options.recordPath else { return DumpSink(json: options.json, writer: nil) }
    let header = MTRecHeader(
        app: "mtdump",
        device: MTRecDevice(id: device.id, builtIn: device.isBuiltIn, sizeMM: device.surfaceSizeMM)
    )
    let writer: MTRecWriter
    do {
        writer = try MTRecWriter(url: URL(fileURLWithPath: path), header: header)
    } catch {
        fail("cannot create \(path): \(error)")
    }
    info("# Recording to \(path)")
    return DumpSink(json: options.json, writer: writer)
}

let sink = makeSink(options: options, device: selected[0])
for device in selected {
    bridge.start(device, sink: sink)
}
let stopHint = options.duration.map { "stopping after \($0) s" } ?? "Ctrl-C to stop"
info("# Streaming frames. Touch the trackpad; \(stopHint).")

func shutdown() -> Never {
    bridge.stopAll()
    sink.finish()
    info("# \(sink.frames.load(ordering: .relaxed)) frame(s)")
    exit(0)
}

signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler { shutdown() }
interrupt.resume()

if let duration = options.duration {
    DispatchQueue.main.asyncAfter(deadline: .now() + duration) { shutdown() }
}
dispatchMain()
