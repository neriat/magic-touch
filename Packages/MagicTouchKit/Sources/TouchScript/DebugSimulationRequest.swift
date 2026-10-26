import Foundation
import GestureEngine
import TouchCore

/// A request to run a simulated gesture inside the running app (debug builds only; docs/13 §9):
/// `magictouch://debug/simulate?gesture=…&at=x,y&hold=ms&device=…&config=/abs/path.json[&frontmost=…][&press=ms]`.
///
/// `mtctl simulate --via-app` builds it; the app's Debug build turns it back into frames and
/// plays them through a second engine whose claim its event tap honors.
public struct DebugSimulationRequest: Sendable, Equatable {
    /// The gesture phrase.
    public var phrase: GesturePhrase
    /// The start centroid (normalized).
    public var start: SIMD2<Double>
    /// Extra rest after landing (milliseconds).
    public var holdMs: Double
    /// The device preset.
    public var device: TouchScript.Device
    /// The config the second engine runs (absolute path).
    public var configPath: String
    /// Pretend this app is frontmost (per-app profiles); `nil` uses the real frontmost app.
    public var frontmost: String?
    /// How long a click keeps the pad pressed (milliseconds); `nil` for the default.
    public var pressMs: Double?

    /// Creates a request.
    public init(
        phrase: GesturePhrase, start: SIMD2<Double>, holdMs: Double, device: TouchScript.Device, configPath: String,
        frontmost: String? = nil, pressMs: Double? = nil
    ) {
        self.phrase = phrase
        self.start = start
        self.holdMs = holdMs
        self.device = device
        self.configPath = configPath
        self.frontmost = frontmost
        self.pressMs = pressMs
    }

    /// The URL the app handles.
    public var url: URL? {
        var components = URLComponents()
        components.scheme = "magictouch"
        components.host = "debug"
        components.path = "/simulate"
        components.queryItems = [
            URLQueryItem(name: "gesture", value: phrase.summary),
            URLQueryItem(name: "at", value: "\(start.x),\(start.y)"),
            URLQueryItem(name: "hold", value: String(Int(holdMs.rounded()))),
            URLQueryItem(name: "device", value: device.name),
            URLQueryItem(name: "config", value: configPath),
        ]
        if let frontmost { components.queryItems?.append(URLQueryItem(name: "frontmost", value: frontmost)) }
        if let pressMs {
            components.queryItems?.append(URLQueryItem(name: "press", value: String(Int(pressMs.rounded()))))
        }
        return components.url
    }

    /// Parses the URL, or returns `nil` when it is not a valid request.
    public init?(url: URL) {
        guard url.scheme == "magictouch", url.host() == "debug", url.path() == "/simulate",
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        let values = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
        guard let gesture = values["gesture"], let phrase = try? GesturePhrase(parsing: gesture),
            let config = values["config"], config.hasPrefix("/")
        else { return nil }
        let point = (values["at"] ?? "0.5,0.5").split(separator: ",").compactMap { Double($0) }
        guard point.count == 2 else { return nil }
        self.phrase = phrase
        start = SIMD2(point[0], point[1])
        holdMs = min(max(Double(values["hold"] ?? "0") ?? 0, 0), 10_000)
        device = TouchScript.Device(name: values["device"] ?? "") ?? .builtIn16
        configPath = config
        frontmost = values["frontmost"].flatMap { $0.isEmpty ? nil : $0 }
        pressMs = values["press"].flatMap(Double.init).map { min(max($0, 0), 10_000) }
    }

    /// The frames to play.
    public func frames() -> [TouchFrame] {
        script().frames()
    }

    /// The frames and presses to play, in time order.
    public func inputs() -> [EngineInput] {
        script().inputs()
    }

    private func script() -> TouchScript {
        phrase.script(start: (start.x, start.y), options: .init(device: device, holdMs: holdMs, pressMs: pressMs))
    }
}

extension TouchScript.Device {
    /// The preset's name for `--device`: `builtIn16`, `builtIn14` or `magicTrackpad`.
    public var name: String {
        switch self {
        case .builtIn14: "builtIn14"
        case .builtIn16: "builtIn16"
        case .magicTrackpad: "magicTrackpad"
        case .custom: "builtIn16"
        }
    }

    /// The preset with this name (case-insensitive; also `14`, `16`, `external`).
    public init?(name: String) {
        switch name.lowercased() {
        case "builtin16", "built-in-16", "16": self = .builtIn16
        case "builtin14", "built-in-14", "14": self = .builtIn14
        case "magictrackpad", "magic-trackpad", "external": self = .magicTrackpad
        default: return nil
        }
    }
}
