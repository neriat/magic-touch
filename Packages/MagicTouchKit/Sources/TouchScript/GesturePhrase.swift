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
        /// The spread changes by ±40% over 300 ms.
        case pinch(PinchDirection)
        /// The fingers turn by `degrees` around their centroid over 300 ms.
        case rotate(RotateDirection, degrees: Double)
        /// `fingers − 1` fingers rest; after 150 ms one more taps beside them for 80 ms.
        case tipTap(Side)
        /// A physical click: down, pressed for 80 ms, released, up (docs/04 §14).
        case click
        /// Two clicks 150 ms apart (release to press) with the fingers resting.
        case doubleClick
        /// The pad pressed for 600 ms.
        case longClick
    }

    /// Options that change how the frames are generated.
    public struct Options: Sendable, Hashable {
        /// Noise added to every reported position.
        public var jitter: Double
        /// Fingers land this many milliseconds apart.
        public var staggerMs: Double
        /// The device preset.
        public var device: TouchScript.Device
        /// Extra time the fingers rest after landing, before they move or press (milliseconds).
        public var holdMs: Double
        /// How long a click, double-click or long click keeps the pad pressed (milliseconds);
        /// `nil` for the motion's default.
        public var pressMs: Double?

        /// Creates options.
        public init(
            jitter: Double = 0, staggerMs: Double = 0, device: TouchScript.Device = .builtIn16, holdMs: Double = 0,
            pressMs: Double? = nil
        ) {
            self.jitter = jitter
            self.staggerMs = staggerMs
            self.device = device
            self.holdMs = holdMs
            self.pressMs = pressMs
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
    /// The distance between neighbouring fingers for pinch and rotate.
    public static let pinchSpacing = 0.15
    /// How much a pinch changes the spread.
    public static let pinchChange = 0.40
    /// How long a pinch or a rotation takes.
    public static let pinchDuration = 0.30
    /// How long the anchor rests before a tip-tap.
    public static let tipTapRest = 0.15
    /// How far beside the anchor a tip-tap lands (normalized x).
    public static let tipTapOffset = 0.15
    /// How long the fingers rest before a click.
    public static let clickRest = 0.05
    /// How long a click keeps the pad pressed.
    public static let clickPress = 0.08
    /// The gap between the release and the second press of a double-click.
    public static let doubleClickGap = 0.15
    /// How long a long click keeps the pad pressed (the default 500 ms plus 100 ms).
    public static let longClickPress = 0.60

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
    /// - `2-finger pinch in` / `pinch out`, `2-finger rotate cw 45` / `rotate ccw 30`
    /// - `tip-tap right`, `3-finger tip-tap left` (the count includes the resting fingers)
    /// - `3-finger click`, `2-finger double click`, `1-finger long click` (physical clicks)
    ///
    /// Pinch, rotate and tip-tap phrases may leave out the count; it defaults to 2.
    public init(parsing phrase: String) throws(ParseError) {
        var words = phrase.lowercased()
            .replacingOccurrences(of: "-finger", with: " finger")
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        if let first = words.first, Int(first) == nil, ["pinch", "rotate", "tip-tap", "tiptap"].contains(first) {
            words.insert("2", at: 0)
        }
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
        if case .tipTap = motion, count < 2 {
            throw ParseError(description: "a tip-tap needs at least 2 fingers (the resting ones plus the tap)")
        }
        if case .pinch = motion, count < 2 { throw ParseError(description: "a pinch needs at least 2 fingers") }
        if case .rotate = motion, count < 2 { throw ParseError(description: "a rotation needs at least 2 fingers") }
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
        var spacing = Self.fingerSpacing
        var count = fingers
        switch motion {
        case .pinch, .rotate: spacing = Self.pinchSpacing
        case .tipTap: count = fingers - 1  // the resting fingers; the tap lands later
        default: break
        }
        let offset = Double(count - 1) / 2
        let offsets = (0..<count).map { (Double($0) - offset) * spacing }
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

    // swiftlint:disable cyclomatic_complexity
    /// The frames for this gesture, starting at `start` (normalized, origin bottom-left).
    public func script(start: (Double, Double) = (0.5, 0.5), options: Options = Options()) -> TouchScript {
        var script = TouchScript(device: options.device)
        if options.jitter > 0 { script = script.jitter(amplitude: options.jitter) }
        let points = startPoints(centroid: start, device: options.device)
        func land(_ script: TouchScript) -> TouchScript {
            let staggered = options.staggerMs > 0 ? script.stagger(ms: options.staggerMs) : script
            let landed = staggered.down(at: points)
            return options.holdMs > 0 ? landed.wait(options.holdMs / 1000) : landed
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
        case .pinch(let direction):
            let factor = direction == .outward ? 1 + Self.pinchChange : 1 - Self.pinchChange
            return land(script).wait(0.05).scale(by: factor, over: Self.pinchDuration).up()
        case .rotate(let direction, let degrees):
            let signed = direction == .counterClockwise ? degrees : -degrees
            return land(script).wait(0.05).rotate(by: signed, over: Self.pinchDuration).up()
        case .tipTap(let side):
            let xs = points.map(\.0)
            let anchorX = xs.reduce(0, +) / Double(xs.count)
            let reach = (xs.max() ?? anchorX) - anchorX + Self.tipTapOffset
            let x = side == .left ? anchorX - reach : anchorX + reach
            return land(script).wait(Self.tipTapRest).down(at: [(x, start.1)])
                .wait(max(0, Self.tapDuration - script.frameInterval)).lift(count: 1).wait(0.1).up()
        case .click:
            let press = options.pressMs.map { $0 / 1000 } ?? Self.clickPress
            return land(script).wait(Self.clickRest).press().wait(press).release().wait(0.03).up()
        case .doubleClick:
            let press = options.pressMs.map { $0 / 1000 } ?? Self.clickPress
            return land(script).wait(Self.clickRest).press().wait(press).release().wait(Self.doubleClickGap).press()
                .wait(press).release().wait(0.03).up()
        case .longClick:
            let press = options.pressMs.map { $0 / 1000 } ?? Self.longClickPress
            return land(script).wait(Self.clickRest).press().wait(press).release().wait(0.03).up()
        }
    }
    // swiftlint:enable cyclomatic_complexity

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
        case .pinch(let direction): return "\(prefix) pinch \(direction.rawValue)"
        case .rotate(let direction, let degrees):
            return "\(prefix) rotate \(direction.rawValue) \(Int(degrees.rounded()))"
        case .tipTap(let side): return "\(prefix) tip-tap \(side.rawValue)"
        case .click: return "\(prefix) click"
        case .doubleClick: return "\(prefix) double click"
        case .longClick: return "\(prefix) long click"
        }
    }
}
