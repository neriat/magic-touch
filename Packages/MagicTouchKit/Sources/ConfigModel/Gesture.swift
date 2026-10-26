/// The motion pattern of a trigger (docs/04 §5, docs/06 §2).
///
/// Encoded as a discriminated union keyed by `"type"`, for example
/// `{ "type": "swipe", "direction": "up" }`. Unknown types decode to ``unsupported(raw:)`` and
/// encode back unchanged.
public enum Gesture: Codable, Sendable, Hashable {
    /// A tap: every finger lands and lifts quickly without moving.
    case tap
    /// Two taps in a row.
    case doubleTap
    /// Fingers held still. With `repeatIntervalMs`, the gesture repeats while held.
    case longPress(repeatIntervalMs: Int?)
    /// A quick movement in one direction. A diagonal direction makes it an 8-way swipe.
    case swipe(direction: Direction)
    /// A swipe that starts at an edge of the pad.
    case edgeSwipe(edge: Edge, direction: Direction)
    /// A continuous slide along an axis.
    case slide(axis: Axis, invert: Bool)
    /// A pinch in or out.
    case pinch(direction: PinchDirection, continuous: Bool)
    /// A rotation.
    case rotate(direction: RotateDirection, continuous: Bool)
    /// A finger tapping beside one that rests.
    case tipTap(side: Side)
    /// A physical click of the pad: pressed and released quickly (docs/04 §14).
    case click
    /// Two physical clicks in a row.
    case doubleClick
    /// A physical click held down. With `repeatIntervalMs`, the gesture repeats while held.
    case longClick(repeatIntervalMs: Int?)
    /// A gesture type this version does not know. Kept as raw JSON.
    case unsupported(raw: JSONValue)

    /// The JSON `"type"` value.
    public var typeName: String {
        switch self {
        case .tap: "tap"
        case .doubleTap: "doubleTap"
        case .longPress: "longPress"
        case .swipe: "swipe"
        case .edgeSwipe: "edgeSwipe"
        case .slide: "slide"
        case .pinch: "pinch"
        case .rotate: "rotate"
        case .tipTap: "tipTap"
        case .click: "click"
        case .doubleClick: "doubleClick"
        case .longClick: "longClick"
        case .unsupported(let raw): raw.typeName ?? "unsupported"
        }
    }

    /// Decodes the gesture from its `"type"` key.
    public init(from decoder: any Decoder) throws {  // swiftlint:disable:this cyclomatic_complexity
        self = try decodeUnion(from: decoder, unsupported: Gesture.unsupported(raw:)) { type, container in
            switch type {
            case "tap": return .tap
            case "doubleTap": return .doubleTap
            case "longPress":
                return .longPress(repeatIntervalMs: try container.decodeIfPresent(Int.self, forKey: "repeatIntervalMs"))
            case "swipe": return .swipe(direction: try container.decode(Direction.self, forKey: "direction"))
            case "edgeSwipe":
                return .edgeSwipe(
                    edge: try container.decode(Edge.self, forKey: "edge"),
                    direction: try container.decode(Direction.self, forKey: "direction"))
            case "slide":
                return .slide(
                    axis: try container.decode(Axis.self, forKey: "axis"),
                    invert: try container.decodeIfPresent(Bool.self, forKey: "invert") ?? false)
            case "pinch":
                return .pinch(
                    direction: try container.decode(PinchDirection.self, forKey: "direction"),
                    continuous: try container.decodeIfPresent(Bool.self, forKey: "continuous") ?? false)
            case "rotate":
                return .rotate(
                    direction: try container.decode(RotateDirection.self, forKey: "direction"),
                    continuous: try container.decodeIfPresent(Bool.self, forKey: "continuous") ?? false)
            case "tipTap": return .tipTap(side: try container.decode(Side.self, forKey: "side"))
            case "click": return .click
            case "doubleClick": return .doubleClick
            case "longClick":
                return .longClick(repeatIntervalMs: try container.decodeIfPresent(Int.self, forKey: "repeatIntervalMs"))
            default: return nil
            }
        }
    }

    /// Encodes the gesture with its `"type"` key.
    public func encode(to encoder: any Encoder) throws {
        if case .unsupported(let raw) = self {
            try raw.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encode(typeName, forKey: "type")
        switch self {
        case .tap, .doubleTap, .click, .doubleClick, .unsupported:
            break
        case .longPress(let repeatIntervalMs), .longClick(let repeatIntervalMs):
            try container.encodeIfPresent(repeatIntervalMs, forKey: "repeatIntervalMs")
        case .swipe(let direction):
            try container.encode(direction, forKey: "direction")
        case .edgeSwipe(let edge, let direction):
            try container.encode(edge, forKey: "edge")
            try container.encode(direction, forKey: "direction")
        case .slide(let axis, let invert):
            try container.encode(axis, forKey: "axis")
            try container.encode(invert, forKey: "invert")
        case .pinch(let direction, let continuous):
            try container.encode(direction, forKey: "direction")
            try container.encode(continuous, forKey: "continuous")
        case .rotate(let direction, let continuous):
            try container.encode(direction, forKey: "direction")
            try container.encode(continuous, forKey: "continuous")
        case .tipTap(let side):
            try container.encode(side, forKey: "side")
        }
    }
}

/// A swipe direction. The four diagonals make a swipe 8-way.
public enum Direction: String, Codable, Sendable, Hashable, CaseIterable {
    /// Toward the top of the pad (y grows).
    case up
    /// Toward the bottom of the pad.
    case down
    /// Toward the left.
    case left
    /// Toward the right.
    case right
    /// Up and to the left.
    case upLeft
    /// Up and to the right.
    case upRight
    /// Down and to the left.
    case downLeft
    /// Down and to the right.
    case downRight

    /// Whether this is one of the four diagonals.
    public var isDiagonal: Bool {
        switch self {
        case .up, .down, .left, .right: false
        case .upLeft, .upRight, .downLeft, .downRight: true
        }
    }

    /// The direction's angle in degrees, counter-clockwise from "right".
    public var angleDegrees: Double {
        switch self {
        case .right: 0
        case .upRight: 45
        case .up: 90
        case .upLeft: 135
        case .left: 180
        case .downLeft: 225
        case .down: 270
        case .downRight: 315
        }
    }

    /// The nearest of the eight directions to an angle in degrees (counter-clockwise from "right").
    public static func nearest(toDegrees degrees: Double) -> Direction {
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let sector = Int((normalized + 22.5) / 45) % 8
        let order: [Direction] = [.right, .upRight, .up, .upLeft, .left, .downLeft, .down, .downRight]
        return order[sector]
    }

    /// An arrow for `mtctl` output and logs.
    public var symbol: String {
        switch self {
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .upLeft: "↖"
        case .upRight: "↗"
        case .downLeft: "↙"
        case .downRight: "↘"
        }
    }
}

/// An edge of the pad.
public enum Edge: String, Codable, Sendable, Hashable, CaseIterable {
    /// The left edge (x = 0).
    case left
    /// The right edge (x = 1).
    case right
    /// The top edge, nearest the screen (y = 1).
    case top
    /// The bottom edge, nearest the user (y = 0).
    case bottom
}

/// A slide axis.
public enum Axis: String, Codable, Sendable, Hashable, CaseIterable {
    /// Up and down.
    case vertical
    /// Left and right.
    case horizontal
}

/// A pinch direction.
public enum PinchDirection: String, Codable, Sendable, Hashable, CaseIterable {
    /// Fingers move together.
    case inward = "in"
    /// Fingers move apart.
    case outward = "out"
}

/// A rotation direction.
public enum RotateDirection: String, Codable, Sendable, Hashable, CaseIterable {
    /// Clockwise.
    case clockwise = "cw"
    /// Counter-clockwise.
    case counterClockwise = "ccw"
}

/// The side of a tip-tap.
public enum Side: String, Codable, Sendable, Hashable, CaseIterable {
    /// To the left of the resting finger.
    case left
    /// To the right of the resting finger.
    case right
}
