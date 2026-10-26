import Foundation

/// Writes a `.mtrec` recording: gzip-compressed JSON Lines (docs/08 §6).
///
/// Not thread-safe. Callers that append from the device callback thread must serialize
/// access, for example with a `Mutex`.
public final class MTRecWriter {
    private let header: MTRecHeader
    private let encoder = MTRecLine.makeEncoder()
    private let compressor: GzipCompressor
    private let handle: FileHandle?
    private var frameCount = 0
    private var firstTimestamp: Double?
    private var lastTimestamp: Double?
    private var isFinished = false

    /// Creates `url` (replacing any existing file) and writes the header line.
    public convenience init(url: URL, header: MTRecHeader) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
        let handle = try FileHandle(forWritingTo: url)
        try self.init(handle: handle, header: header) { try handle.write(contentsOf: $0) }
    }

    /// Creates a writer that passes compressed bytes to `output`, and writes the header line.
    public convenience init(header: MTRecHeader, output: @escaping (Data) throws -> Void) throws {
        try self.init(handle: nil, header: header, output: output)
    }

    private init(handle: FileHandle?, header: MTRecHeader, output: @escaping (Data) throws -> Void) throws {
        self.header = header
        self.handle = handle
        compressor = try GzipCompressor(output: output)
        try writeLine(
            MTRecLine.Header(
                version: header.version, app: header.app, os: header.os, device: header.device,
                created: header.created, note: header.note
            )
        )
    }

    /// The number of frames written so far.
    public var framesWritten: Int { frameCount }

    /// Appends a frame line.
    public func append(_ frame: TouchFrame) throws {
        let line = MTRecLine.Frame(
            t: frame.timestamp,
            n: frame.frameNumber,
            d: frame.deviceID == header.device.id ? nil : frame.deviceID,
            touches: frame.touches.map(MTRecLine.Touch.init)
        )
        try writeLine(line)
        frameCount += 1
        if firstTimestamp == nil { firstTimestamp = frame.timestamp }
        lastTimestamp = frame.timestamp
    }

    /// Appends a press or release line (docs/04 §14).
    public func append(_ button: ButtonEvent) throws {
        try writeLine(MTRecLine.Button(t: button.timestamp, phase: button.phase, button: button.button))
    }

    /// Appends a context line.
    public func append(_ context: MTRecContext) throws {
        try writeLine(MTRecLine.Context(t: context.timestamp, frontmost: context.frontmost))
    }

    /// Writes the footer line and closes the file. Further appends are ignored.
    public func finish() throws {
        guard !isFinished else { return }
        let duration = (lastTimestamp ?? 0) - (firstTimestamp ?? 0)
        try writeLine(MTRecLine.Footer(frames: frameCount, duration: duration))
        isFinished = true
        try compressor.finish()
        try handle?.close()
    }

    private func writeLine(_ value: some Encodable) throws {
        guard !isFinished else { return }
        var data = try encoder.encode(value)
        data.append(0x0A)  // "\n"
        try compressor.write(data)
    }

    /// One frame as a standalone JSON line (without the trailing newline), in the `.mtrec`
    /// frame-line format with the device ID always present. Used by `mtdump --json`.
    public static func jsonLine(for frame: TouchFrame) throws -> String {
        let line = MTRecLine.Frame(
            t: frame.timestamp,
            n: frame.frameNumber,
            d: frame.deviceID,
            touches: frame.touches.map(MTRecLine.Touch.init)
        )
        return String(bytes: try MTRecLine.makeEncoder().encode(line), encoding: .utf8) ?? ""
    }

    /// Encodes a whole recording into `.mtrec` bytes.
    public static func encode(_ recording: MTRecording) throws -> Data {
        var data = Data()
        let writer = try MTRecWriter(header: recording.header) { data.append($0) }
        var contexts = recording.contexts[...]
        var buttons = recording.buttons[...]
        for frame in recording.frames {
            while let context = contexts.first, context.timestamp <= frame.timestamp {
                try writer.append(context)
                contexts = contexts.dropFirst()
            }
            while let button = buttons.first, button.timestamp <= frame.timestamp {
                try writer.append(button)
                buttons = buttons.dropFirst()
            }
            try writer.append(frame)
        }
        for context in contexts {
            try writer.append(context)
        }
        for button in buttons {
            try writer.append(button)
        }
        try writer.finish()
        return data
    }
}

/// Reads `.mtrec` recordings (docs/08 §6).
public enum MTRecReader {
    /// Reads and decodes the recording at `url`.
    public static func read(contentsOf url: URL) throws -> MTRecording {
        try decode(Data(contentsOf: url))
    }

    /// Decodes `.mtrec` bytes. Plain (uncompressed) JSON Lines are accepted too.
    ///
    /// Unknown line types are skipped, so newer minor additions stay readable.
    public static func decode(_ data: Data) throws -> MTRecording {
        let isGzip = data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
        let text = isGzip ? try Gzip.decompress(data) : data
        var parser = Parser()
        var lineNumber = 0
        for line in text.split(separator: 0x0A, omittingEmptySubsequences: true) {
            lineNumber += 1
            do {
                try parser.parse(Data(line))
            } catch let error as MTRecError {
                throw error
            } catch {
                throw MTRecError.malformedLine(lineNumber)
            }
        }
        guard let header = parser.header else { throw MTRecError.missingHeader }
        return MTRecording(
            header: header, frames: parser.frames, contexts: parser.contexts, buttons: parser.buttons,
            footer: parser.footer)
    }

    /// Accumulates decoded lines.
    private struct Parser {
        let decoder = MTRecLine.makeDecoder()
        var header: MTRecHeader?
        var frames: [TouchFrame] = []
        var contexts: [MTRecContext] = []
        var buttons: [ButtonEvent] = []
        var footer: MTRecFooter?

        mutating func parse(_ lineData: Data) throws {
            let kind = try decoder.decode(MTRecLine.Kind.self, from: lineData)
            if header == nil, kind.type != "header" { throw MTRecError.missingHeader }
            switch kind.type {
            case "header":
                let line = try decoder.decode(MTRecLine.Header.self, from: lineData)
                guard line.version <= MTRecHeader.currentVersion else {
                    throw MTRecError.unsupportedVersion(line.version)
                }
                header = MTRecHeader(
                    version: line.version, app: line.app, os: line.os, device: line.device,
                    created: line.created, note: line.note
                )
            case "frame":
                let line = try decoder.decode(MTRecLine.Frame.self, from: lineData)
                frames.append(
                    TouchFrame(
                        deviceID: line.d ?? header?.device.id ?? 0,
                        timestamp: line.t,
                        frameNumber: line.n,
                        touches: line.touches.map(\.touchPoint)
                    )
                )
            case "context":
                let line = try decoder.decode(MTRecLine.Context.self, from: lineData)
                contexts.append(MTRecContext(timestamp: line.t, frontmost: line.frontmost))
            case "button":
                let line = try decoder.decode(MTRecLine.Button.self, from: lineData)
                buttons.append(ButtonEvent(timestamp: line.t, phase: line.phase, button: line.button))
            case "footer":
                let line = try decoder.decode(MTRecLine.Footer.self, from: lineData)
                footer = MTRecFooter(frames: line.frames, duration: line.duration)
            default:
                break  // unknown line types are skipped
            }
        }
    }
}
