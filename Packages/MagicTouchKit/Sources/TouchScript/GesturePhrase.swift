import ConfigModel
import Foundation

/// A gesture described by a short phrase, such as `"3-finger tap"` or
/// `"2-finger edge-swipe from right going left"` (docs/13 §2). `mtctl simulate` turns it into
/// frames with ``script(start:options:)``.
public struct GesturePhrase: Sendable, Hashable {
    /// What the fingers do.
    public enum Motion: Sendable, Hashable {
        /// Down, then lifted after 80 ms with no movement.
        case tap
        /// Two taps 150 ms apart.
        case doubleTap
        /// Held still for 700 ms.
        case longPress
        /// Moves 30% in 200 ms.
        case swipe(Direction)
        /// Starts within the edge band, then moves 30% in 200 ms.
        case edgeSwipe(edge: Edge, direction: Direction)
        /// Moves `distance` (normalized) along a direction over 400 ms.
        case slide(Direction, distance: Double)
    }

    /// Options that change how the frames are generated.
    public struct Options: Sendable, Hashable {
        /// Noise added to every reported position.
        public var jitter: Double
        /// Fingers land this many milliseconds apart.
        public var staggerMs: Double
        /// The device preset.
        public var device: TouchScript.Device

        /// Creates options.
        public init(jitter: Double = 0, staggerMs: Double = 0, device: TouchScript.Device = .builtIn16) {
            self.jitter = jitter
            self.staggerMs = staggerMs
            self.device = device
        }
    }

    /// A phrase that could not be parsed.
    public struct ParseError: Error, Equatable, CustomStringConvertible {
        /// What went wrong.
        public let description: String
    }

    /// The finger count, 1…5.
    public var fingers: Int
    /// What the fingers do.
    public var motion: Motion

    /// How far a swipe moves.
    public static let swipeDistance = 0.30
    /// How long a swipe takes.
    public static let swipeDuration = 0.20
    /// How long a tap lasts.
    public static let tapDuration = 0.08
    /// The gap between the two taps of a double-tap.
    public static let doubleTapGap = 0.15
    /// How long a long-press is held.
    public static let longPressDuration = 0.70
    /// How long a slide takes.
    public static let slideDuration = 0.40
    /// The distance between neighbouring fingers.
    public static let fingerSpacing = 0.05

    /// Creates a phrase.
    public init(fingers: Int, motion: Motion) {
        self.fingers = fingers
        self.motion = motion
    }

    /// Parses a phrase. Accepted forms (case-insensitive):
    ///
    /// - `3-finger tap`, `2 fingers double-tap`, `1-finger long-press`
    /// - `4-finger swipe up` (`down`, `left`, `right`, `up-left`, `up-right`, `down-left`, `down-right`)
    /// - `2-finger edge-swipe from right going left` (the direction defaults to away from the edge)
    /// - `2-finger slide up 25%`
    ///
    /// Pinch, rotate and tip-tap phrases are recognized but rejected until their recognizers
    /// exist (M4).
    public init(parsing phrase: String) throws(ParseError) {
        var words = phrase.lowercased()
            .replacingOccurrences(of: "-finger", with: " finger")
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        guard let first = words.first, let count = Int(first) else {
            throw ParseError(description: "a phrase starts with the finger count, such as \"3-finger tap\"")
        }
        guard (1...5).contains(count) else { throw ParseError(description: "fingers must be 1–5, not \(count)") }
        words.removeFirst()
        if let next = words.first, next == "finger" || next == "fingers" { words.removeFirst() }
        guard let verb = words.first else {
            throw ParseError(description: "missing the gesture after the finger count")
        }
        words.removeFirst()
        fingers = count
        motion = try Self.motion(verb: verb, rest: words)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func motion(verb: String, rest: [String]) throws(ParseError) -> Motion {
        switch verb {
        case "tap":
            try expectEnd(rest, after: verb)
            return .tap
        case "double-tap", "doubletap", "double":
            let remaining = verb == "double" && rest.first == "tap" ? Array(rest.dropFirst()) : rest
            try expectEnd(remaining, after: "double-tap")
            return .doubleTap
        case "long-press", "longpress", "long":
            let remaining = verb == "long" && rest.first == "press" ? Array(rest.dropFirst()) : rest
            try expectEnd(remaining, after: "long-press")
            return .longPress
        case "swipe":
            guard let word = rest.first, let direction = direction(word) else {
                throw ParseError(description: "swipe needs a direction: up, down, left, right, up-left, …")
            }
            try expectEnd(Array(rest.dropFirst()), after: "swipe \(word)")
            return .swipe(direction)
        case "edge-swipe", "edgeswipe":
            return try edgeSwipe(rest)
        case "slide":
            guard let word = rest.first, let direction = direction(word), !direction.isDiagonal else {
                throw ParseError(description: "slide needs a direction: up, down, left or right")
            }
            var distance = 0.25
            if rest.count > 1 {
                let text = rest[1].hasSuffix("%") ? String(rest[1].dropLast()) : rest[1]
                guard let percent = Double(text), percent > 0, percent <= 100 else {
                    throw ParseError(description: "slide distance must be a percentage such as 25%")
                }
                distance = percent / 100
                try expectEnd(Array(rest.dropFirst(2)), after: "slide")
            }
            return .slide(direction, distance: distance)
        case "pinch", "rotate", "tip-tap", "tiptap":
            throw ParseError(description: "\(verb) gestures arrive in M4; this build can't simulate them yet")
        default:
            throw ParseError(
                description: "unknown gesture \"\(verb)\"; use tap, double-tap, long-press, swipe, edge-swipe or slide")
        }
    }

    private static func edgeSwipe(_ rest: [String]) throws(ParseError) -> Motion {
        var words = rest
        if words.first == "from" { words.removeFirst() }
        guard let edgeWord = words.first, let edge = Edge(rawValue: edgeWord) else {
            throw ParseError(description: "edge-swipe needs an edge: from left, right, top or bottom")
        }
        words.removeFirst()
        if words.first == "edge" { words.removeFirst() }
        var direction: Direction
        switch edge {
        case .left: direction = .right
        case .right: direction = .left
        case .top: direction = .down
        case .bottom: direction = .up
        }
        if let word = words.first {
            if word == "going" || word == "to" || word == "toward" { words.removeFirst() }
            guard let name = words.first, let parsed = Self.direction(name) else {
                throw ParseError(description: "edge-swipe direction must be up, down, left, right or a diagonal")
            }
            direction = parsed
            words.removeFirst()
        }
        try expectEnd(words, after: "edge-swipe")
        return .edgeSwipe(edge: edge, direction: direction)
    }

    private static func expectEnd(_ words: [String], after: String) throws(ParseError) {
        guard words.isEmpty else {
            throw ParseError(description: "unexpected \"\(words.joined(separator: " "))\" after \"\(after)\"")
        }
    }

    /// Parses a direction word such as `up`, `up-left` or `upleft`.
    public static func direction(_ word: String) -> Direction? {
        switch word.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "") {
        case "up": .up
        case "down": .down
        case "left": .left
        case "right": .right
        case "upleft": .upLeft
        case "upright": .upRight
        case "downleft": .downLeft
        case "downright": .downRight
        default: nil
        }
    }

    /// The unit vector of a direction (normalized pad coordinates, y up).
    static func vector(_ direction: Direction) -> (Double, Double) {
        let radians = direction.angleDegrees * .pi / 180
        let x = (cos(radians) * 1e6).rounded() / 1e6
        let y = (sin(radians) * 1e6).rounded() / 1e6
        return (x, y)
    }

    /// The finger positions for a start centroid. Edge-swipes from the left or right stack the
    /// fingers vertically inside the edge band; everything else lays them out in a row.
    public func startPoints(centroid: (Double, Double), device: TouchScript.Device = .builtIn16) -> [(Double, Double)] {
        let spacing = Self.fingerSpacing
        let offset = Double(fingers - 1) / 2
        let offsets = (0..<fingers).map { (Double($0) - offset) * spacing }
        if case .edgeSwipe(let edge, _) = motion {
            // Inside the default 5% band (short-axis units) on any device aspect ratio.
            let inset = 0.012
            switch edge {
            case .left: return offsets.map { (inset, centroid.1 + $0) }
            case .right: return offsets.map { (1 - inset, centroid.1 + $0) }
            case .bottom: return offsets.map { (centroid.0 + $0, inset) }
            case .top: return offsets.map { (centroid.0 + $0, 1 - inset) }
            }
        }
        return offsets.map { (centroid.0 + $0, centroid.1) }
    }

    /// The frames for this gesture, starting at `start` (normalized, origin bottom-left).
    public func script(start: (Double, Double) = (0.5, 0.5), options: Options = Options()) -> TouchScript {
        var script = TouchScript(device: options.device)
        if options.jitter > 0 { script = script.jitter(amplitude: options.jitter) }
        let points = startPoints(centroid: start, device: options.device)
        func land(_ script: TouchScript) -> TouchScript {
            let staggered = options.staggerMs > 0 ? script.stagger(ms: options.staggerMs) : script
            return staggered.down(at: points)
        }
        switch motion {
        case .tap:
            return land(script).wait(max(0, Self.tapDuration - script.frameInterval)).up()
        case .doubleTap:
            let first = land(script).wait(max(0, Self.tapDuration - script.frameInterval)).up()
            return land(first.pause(Self.doubleTapGap)).wait(max(0, Self.tapDuration - script.frameInterval)).up()
        case .longPress:
            return land(script).wait(Self.longPressDuration).up()
        case .swipe(let direction), .edgeSwipe(_, let direction):
            let unit = Self.vector(direction)
            let delta = (unit.0 * Self.swipeDistance, unit.1 * Self.swipeDistance)
            return land(script).wait(0.03).move(by: delta, over: Self.swipeDuration).up()
        case .slide(let direction, let distance):
            let unit = Self.vector(direction)
            return land(script).wait(0.05).move(by: (unit.0 * distance, unit.1 * distance), over: Self.slideDuration)
                .up()
        }
    }

    /// A short description such as "3-finger tap" or "4-finger swipe up".
    public var summary: String {
        let prefix = "\(fingers)-finger"
        switch motion {
        case .tap: return "\(prefix) tap"
        case .doubleTap: return "\(prefix) double-tap"
        case .longPress: return "\(prefix) long-press"
        case .swipe(let direction): return "\(prefix) swipe \(direction.rawValue)"
        case .edgeSwipe(let edge, let direction):
            return "\(prefix) edge-swipe from \(edge.rawValue) going \(direction.rawValue)"
        case .slide(let direction, let distance):
            return "\(prefix) slide \(direction.rawValue) \(Int((distance * 100).rounded()))%"
        }
    }
}
