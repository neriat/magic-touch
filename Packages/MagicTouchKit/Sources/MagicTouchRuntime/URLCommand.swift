import Foundation

/// A `magictouch://` URL (docs/09 §9), parsed. Pure, so the routing is unit-tested; the app
/// performs the commands.
///
/// - `magictouch://toggle` toggles the global switch
/// - `magictouch://pause?minutes=N` pauses for N minutes (default 15, 1…1440)
/// - `magictouch://resume` ends a pause
/// - `magictouch://reload` reloads the config
/// - `magictouch://request-accessibility` shows the system Accessibility prompt (`mtctl doctor --fix`)
/// - `magictouch://debug/…` is for Debug builds only (docs/13 §9)
public enum URLCommand: Sendable, Equatable {
    /// Toggle the global switch.
    case toggle
    /// Pause for this many minutes.
    case pause(minutes: Int)
    /// End a pause.
    case resume
    /// Reload the config.
    case reload
    /// Show the Accessibility prompt.
    case requestAccessibility
    /// A debug command (Debug builds only).
    case debug(URL)
    /// Not a command: the message says why.
    case invalid(String)

    /// The pause when `minutes` is missing.
    public static let defaultPauseMinutes = 15
    /// The longest pause a URL can ask for (a day).
    public static let maxPauseMinutes = 24 * 60

    /// Parses `url`.
    public init(url: URL) {
        guard url.scheme?.lowercased() == "magictouch" else {
            self = .invalid("not a magictouch:// URL")
            return
        }
        let host = (url.host() ?? url.path()).lowercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch host {
        case "toggle": self = .toggle
        case "resume": self = .resume
        case "reload": self = .reload
        case "request-accessibility": self = .requestAccessibility
        case "debug": self = .debug(url)
        case "pause":
            guard let text = query.first(where: { $0.name == "minutes" })?.value else {
                self = .pause(minutes: Self.defaultPauseMinutes)
                return
            }
            guard let minutes = Int(text), (1...Self.maxPauseMinutes).contains(minutes) else {
                self = .invalid("minutes must be a whole number from 1 to \(Self.maxPauseMinutes)")
                return
            }
            self = .pause(minutes: minutes)
        default:
            self = .invalid("unknown command \"\(host)\"")
        }
    }
}

extension MagicTouchRuntime {
    /// Performs a URL command that only needs the runtime (toggle, pause, resume, reload) and
    /// returns `true`; returns `false` for the commands the app handles itself.
    @discardableResult
    public func perform(_ command: URLCommand) -> Bool {
        switch command {
        case .toggle:
            setEnabled(!isEnabled)
        case .pause(let minutes):
            pause(until: Date().addingTimeInterval(Double(minutes) * 60))
        case .resume:
            if pausedUntil != nil { pause(until: nil) }
        case .reload:
            reloadConfig()
        case .requestAccessibility, .debug:
            return false
        case .invalid(let reason):
            activity.write("STATE", "Ignored URL: \(reason)")
        }
        return true
    }
}
