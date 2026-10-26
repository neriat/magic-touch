import Foundation

/// The device a recording was captured on.
public struct MTRecDevice: Sendable, Hashable, Codable {
    /// The MultitouchSupport device ID.
    public var id: UInt64
    /// Whether it is the built-in trackpad.
    public var builtIn: Bool
    /// The surface size in millimetres, if known.
    public var sizeMM: SIMD2<Float>?

    /// Creates a device description.
    public init(id: UInt64, builtIn: Bool, sizeMM: SIMD2<Float>?) {
        self.id = id
        self.builtIn = builtIn
        self.sizeMM = sizeMM
    }

    /// Creates a device description from a ``DeviceInfo``.
    public init(_ device: DeviceInfo) {
        self.init(id: device.id, builtIn: device.isBuiltIn, sizeMM: device.surfaceSizeMM)
    }
}

/// The first line of a `.mtrec` file (docs/08 §6).
public struct MTRecHeader: Sendable, Hashable {
    /// The format version this code writes and reads.
    public static let currentVersion = 1

    /// The format version.
    public var version: Int
    /// The app version that wrote the file.
    public var app: String
    /// The macOS version, such as "26.1".
    public var os: String
    /// The recorded device.
    public var device: MTRecDevice
    /// When the recording started.
    public var created: Date
    /// An optional note from the user.
    public var note: String?

    /// Creates a header.
    public init(
        version: Int = MTRecHeader.currentVersion,
        app: String,
        os: String = MTRecHeader.currentOSVersion,
        device: MTRecDevice,
        created: Date = Date(),
        note: String? = nil
    ) {
        self.version = version
        self.app = app
        self.os = os
        self.device = device
        self.created = created
        self.note = note
    }

    /// The running macOS version as "major.minor".
    public static var currentOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
    }
}

/// A context line: what was frontmost at a point in time.
public struct MTRecContext: Sendable, Hashable {
    /// The frame-clock timestamp.
    public var timestamp: Double
    /// The frontmost app's bundle ID.
    public var frontmost: String?

    /// Creates a context entry.
    public init(timestamp: Double, frontmost: String?) {
        self.timestamp = timestamp
        self.frontmost = frontmost
    }
}

/// The last line of a `.mtrec` file.
public struct MTRecFooter: Sendable, Hashable {
    /// The number of frame lines.
    public var frames: Int
    /// Seconds between the first and the last frame.
    public var duration: Double

    /// Creates a footer.
    public init(frames: Int, duration: Double) {
        self.frames = frames
        self.duration = duration
    }
}

/// A decoded `.mtrec` file.
public struct MTRecording: Sendable, Hashable {
    /// The header.
    public var header: MTRecHeader
    /// The frames, in file order.
    public var frames: [TouchFrame]
    /// The context entries, in file order.
    public var contexts: [MTRecContext]
    /// The physical presses and releases (docs/04 §14), in file order.
    public var buttons: [ButtonEvent]
    /// The footer, or nil if the recording was cut off.
    public var footer: MTRecFooter?

    /// Creates a recording.
    public init(
        header: MTRecHeader, frames: [TouchFrame], contexts: [MTRecContext] = [], buttons: [ButtonEvent] = [],
        footer: MTRecFooter?
    ) {
        self.header = header
        self.frames = frames
        self.contexts = contexts
        self.buttons = buttons
        self.footer = footer
    }

    /// The frames and the presses in time order, for the engine.
    public var inputs: [EngineInput] {
        (frames.map(EngineInput.frame) + buttons.map(EngineInput.button)).enumerated()
            .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
            .map(\.element)
    }

    /// Seconds between the first and the last frame.
    public var duration: Double {
        guard let first = frames.first, let last = frames.last else { return 0 }
        return last.timestamp - first.timestamp
    }
}

/// Errors from reading a `.mtrec` file.
public enum MTRecError: Error, Equatable, CustomStringConvertible {
    /// The first line is not a header.
    case missingHeader
    /// The file was written by a newer version of the format.
    case unsupportedVersion(Int)
    /// A line is not valid JSON for its type.
    case malformedLine(Int)

    /// A readable description.
    public var description: String {
        switch self {
        case .missingHeader: "The recording has no header line"
        case .unsupportedVersion(let version):
            "The recording uses format version \(version), which is newer than this app"
        case .malformedLine(let line): "Line \(line) of the recording is malformed"
        }
    }
}

// MARK: - Line encoding

// The keys are fixed by the file format, so they are allowed to be short.
// swiftlint:disable identifier_name
/// The JSON shape of each line (docs/08 §6). Keys are short to keep files small.
///
/// Beyond the documented keys, frame lines carry `d` (device ID) when it differs from the
/// header's device, and touches carry `mm` (absolute position) when it is non-zero, so a
/// round trip is lossless.
enum MTRecLine {
    struct Kind: Decodable {
        var type: String
    }

    struct Header: Codable {
        var type = "header"
        var version: Int
        var app: String
        var os: String
        var device: MTRecDevice
        var created: Date
        var note: String?
    }

    struct Touch: Codable {
        var id: Int32
        var p: SIMD2<Float>
        var v: SIMD2<Float>
        var s: Float
        var a: Float
        var ma: Float
        var mi: Float
        var ph: TouchPhase
        var mm: SIMD2<Float>?

        init(_ touch: TouchPoint) {
            id = touch.id
            p = touch.position
            v = touch.velocity
            s = touch.size
            a = touch.angle
            ma = touch.majorAxis
            mi = touch.minorAxis
            ph = touch.phase
            mm = touch.positionMM == .zero ? nil : touch.positionMM
        }

        var touchPoint: TouchPoint {
            TouchPoint(
                id: id, phase: ph, position: p, velocity: v, size: s, angle: a,
                majorAxis: ma, minorAxis: mi, positionMM: mm ?? .zero
            )
        }
    }

    struct Frame: Codable {
        var type = "frame"
        var t: Double
        var n: Int32
        var d: UInt64?
        var touches: [Touch]
    }

    struct Context: Codable {
        var type = "context"
        var t: Double
        var frontmost: String?
    }

    struct Button: Codable {
        var type = "button"
        var t: Double
        var phase: ButtonEvent.Phase
        var button: ButtonEvent.Button
    }

    struct Footer: Codable {
        var type = "footer"
        var frames: Int
        var duration: Double
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
// swiftlint:enable identifier_name
