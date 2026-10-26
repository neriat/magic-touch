import Foundation
import Testing

@testable import TouchCore

@Suite struct MTRecTests {
    static let header = MTRecHeader(
        app: "0.1.0",
        os: "26.1",
        device: MTRecDevice(id: 504_403_158_265_495_663, builtIn: true, sizeMM: [124.8, 76.8]),
        created: Date(timeIntervalSince1970: 1_790_000_000),
        note: "3-finger tap misfire"
    )

    static func sampleRecording() -> MTRecording {
        let device = header.device.id
        let touches = [
            TouchPoint(
                id: 3, phase: .began, position: [0.81, 0.42], velocity: [0, 1.2], size: 0.9, angle: 1.57,
                majorAxis: 12.1, minorAxis: 9.4, positionMM: [31.2, -4.5]),
            TouchPoint(id: 4, phase: .hovering, position: [0.2, 0.9]),
        ]
        return MTRecording(
            header: header,
            frames: [
                TouchFrame(deviceID: device, timestamp: 1234.5678, frameNumber: 101, touches: touches),
                TouchFrame(deviceID: device, timestamp: 1234.5761, frameNumber: 102, touches: []),
                TouchFrame(deviceID: 7, timestamp: 1234.59, frameNumber: 5, touches: [touches[0]]),
            ],
            contexts: [MTRecContext(timestamp: 1234.57, frontmost: "com.apple.Safari")],
            footer: MTRecFooter(frames: 3, duration: 1234.59 - 1234.5678)
        )
    }

    @Test func roundTripsInMemory() throws {
        let recording = Self.sampleRecording()
        let data = try MTRecWriter.encode(recording)
        #expect(data.prefix(2) == Data([0x1F, 0x8B]))  // gzip magic
        let decoded = try MTRecReader.decode(data)
        #expect(decoded == recording)
    }

    @Test func roundTripsThroughAFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "mtrec-\(UUID().uuidString).mtrec")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Self.sampleRecording()

        let writer = try MTRecWriter(url: url, header: recording.header)
        try writer.append(recording.frames[0])
        try writer.append(recording.contexts[0])
        try writer.append(recording.frames[1])
        try writer.append(recording.frames[2])
        #expect(writer.framesWritten == 3)
        try writer.finish()

        let decoded = try MTRecReader.read(contentsOf: url)
        #expect(decoded == recording)
        #expect(decoded.duration == recording.footer?.duration)
    }

    @Test func writesTheDocumentedLineFormat() throws {
        let text = try #require(
            String(bytes: Gzip.decompress(MTRecWriter.encode(Self.sampleRecording())), encoding: .utf8))
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 6)
        let objects = try lines.map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        #expect(objects.map { $0["type"] as? String } == ["header", "frame", "context", "frame", "frame", "footer"])
        #expect(objects[0]["version"] as? Int == 1)
        #expect(objects[0]["created"] as? String == "2026-09-21T14:13:20Z")
        let touch = try #require((objects[1]["touches"] as? [[String: Any]])?.first)
        #expect(Set(touch.keys) == ["id", "p", "v", "s", "a", "ma", "mi", "ph", "mm"])
        #expect(touch["ph"] as? String == "began")
        #expect(objects[1]["d"] == nil)  // same device as the header
        #expect(objects[4]["d"] as? Int == 7)
    }

    @Test func writesTheFooterLast() throws {
        let text = try #require(
            String(bytes: Gzip.decompress(MTRecWriter.encode(Self.sampleRecording())), encoding: .utf8))
        let last = try #require(text.split(separator: "\n").last)
        #expect(last.contains("\"type\":\"footer\""))
        #expect(last.contains("\"frames\":3"))
    }

    @Test func skipsUnknownLineTypesAndAcceptsPlainJSONLines() throws {
        let text = """
            {"type":"header","version":1,"app":"x","os":"26.0","device":{"id":1,"builtIn":false},\
            "created":"2026-10-11T12:00:00Z"}
            {"type":"frame","t":1.5,"n":2,"touches":[]}
            {"type":"futureThing","value":3}
            {"type":"footer","frames":1,"duration":0}
            """
        let recording = try MTRecReader.decode(Data(text.utf8))
        #expect(recording.frames == [TouchFrame(deviceID: 1, timestamp: 1.5, frameNumber: 2, touches: [])])
        #expect(recording.header.device.sizeMM == nil)
        #expect(recording.header.note == nil)
    }

    @Test func rejectsBadInput() throws {
        #expect(throws: MTRecError.missingHeader) {
            try MTRecReader.decode(Data(#"{"type":"frame","t":1,"n":1,"touches":[]}"#.utf8))
        }
        #expect(throws: MTRecError.unsupportedVersion(2)) {
            try MTRecReader.decode(
                Data(
                    (#"{"type":"header","version":2,"app":"x","os":"1","device":{"id":1,"builtIn":true},"#
                        + #""created":"2026-10-11T12:00:00Z"}"#).utf8))
        }
        #expect(throws: MTRecError.malformedLine(2)) {
            try MTRecReader.decode(
                Data(
                    """
                    {"type":"header","version":1,"app":"x","os":"1","device":{"id":1,"builtIn":true},\
                    "created":"2026-10-11T12:00:00Z"}
                    {"type":"frame","t":"soon"}
                    """.utf8))
        }
        let truncated = try MTRecWriter.encode(Self.sampleRecording()).dropLast(12)
        #expect(throws: GzipError.truncated) { try MTRecReader.decode(Data(truncated)) }
    }

    @Test func jsonLineAlwaysCarriesTheDevice() throws {
        let frame = TouchFrame(deviceID: 9, timestamp: 2, frameNumber: 3, touches: [])
        let line = try MTRecWriter.jsonLine(for: frame)
        #expect(line.contains("\"d\":9"))
        #expect(!line.contains("\n"))
    }

    @Test func gzipRoundTripsLargeInput() throws {
        let input = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 * 31) })
        #expect(try Gzip.decompress(Gzip.compress(input)) == input)
    }

    @Test func pressesRoundTripAsButtonLines() throws {
        var recording = Self.sampleRecording()
        let start = recording.frames.first?.timestamp ?? 0
        recording.buttons = [
            ButtonEvent(timestamp: start + 0.0001, phase: .down, button: .primary),
            ButtonEvent(timestamp: start + 0.5, phase: .up, button: .primary),
        ]
        let data = try MTRecWriter.encode(recording)
        let decoded = try MTRecReader.decode(data)
        #expect(decoded.buttons == recording.buttons)
        #expect(decoded.frames == recording.frames)
        let text = String(bytes: try Gzip.decompress(data), encoding: .utf8) ?? ""
        #expect(text.contains(#""type":"button""#) && text.contains(#""phase":"down""#))
        #expect(decoded.inputs.map(\.timestamp) == decoded.inputs.map(\.timestamp).sorted())
    }
}

@Suite struct ButtonActivityTests {
    @Test func readerSeesEachPressAndReleaseOnce() {
        let cell = ButtonActivityCell()
        cell.record(.down, button: .primary, at: 5)
        var reader = ButtonActivityReader(cell: cell)
        #expect(reader.drain().isEmpty)  // what the cell held before the reader started
        cell.record(.down, button: .secondary, at: 10)
        cell.record(.up, button: .secondary, at: 10.1)
        let events = reader.drain()
        #expect(events.map(\.phase) == [.down, .up])
        #expect(events.map(\.button) == [.secondary, .secondary])
        #expect(abs(events[0].timestamp - 10) < 1e-9 && abs(events[1].timestamp - 10.1) < 1e-9)
        #expect(reader.drain().isEmpty)
    }

    @Test func releaseBeforeTheNextPressStaysInOrder() {
        let cell = ButtonActivityCell()
        var reader = ButtonActivityReader(cell: cell)
        cell.record(.down, button: .primary, at: 1)
        _ = reader.drain()
        cell.record(.up, button: .primary, at: 1.1)
        cell.record(.down, button: .primary, at: 1.3)
        #expect(reader.drain().map(\.phase) == [.up, .down])
    }
}
