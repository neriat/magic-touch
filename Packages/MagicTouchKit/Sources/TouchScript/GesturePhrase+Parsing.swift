import ConfigModel
import Foundation

/// Parsing the words after the finger count (docs/13 §2).
extension GesturePhrase {
    // swiftlint:disable:next cyclomatic_complexity
    static func motion(verb: String, rest: [String]) throws(ParseError) -> Motion {
        if let click = try click(verb: verb, rest: rest) { return click }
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
            return try slide(rest)
        case "pinch":
            guard let word = rest.first, let direction = PinchDirection(rawValue: word) else {
                throw ParseError(description: "pinch needs a direction: in or out")
            }
            try expectEnd(Array(rest.dropFirst()), after: "pinch \(word)")
            return .pinch(direction)
        case "rotate":
            return try rotate(rest)
        case "tip-tap", "tiptap":
            guard let word = rest.first, let side = Side(rawValue: word) else {
                throw ParseError(description: "tip-tap needs a side: left or right")
            }
            try expectEnd(Array(rest.dropFirst()), after: "tip-tap \(word)")
            return .tipTap(side)
        default:
            throw ParseError(
                description: "unknown gesture \"\(verb)\"; use tap, double-tap, long-press, swipe, edge-swipe, slide, "
                    + "pinch, rotate, tip-tap, click, double click or long click")
        }
    }

    /// `click`, `double click` (`double-click`, `doubleclick`) and `long click`, or `nil` for
    /// another gesture.
    static func click(verb: String, rest: [String]) throws(ParseError) -> Motion? {
        var words = rest
        let motion: Motion
        let name: String
        switch verb {
        case "click": (motion, name) = (.click, "click")
        case "double-click", "doubleclick": (motion, name) = (.doubleClick, "double click")
        case "long-click", "longclick": (motion, name) = (.longClick, "long click")
        case "double" where rest.first == "click":
            (motion, name) = (.doubleClick, "double click")
            words.removeFirst()
        case "long" where rest.first == "click":
            (motion, name) = (.longClick, "long click")
            words.removeFirst()
        default: return nil
        }
        try expectEnd(words, after: name)
        return motion
    }

    static func rotate(_ rest: [String]) throws(ParseError) -> Motion {
        guard let word = rest.first else { throw ParseError(description: "rotate needs a direction: cw or ccw") }
        let direction: RotateDirection
        switch word {
        case "cw", "clockwise": direction = .clockwise
        case "ccw", "counterclockwise", "counter-clockwise", "anticlockwise": direction = .counterClockwise
        default: throw ParseError(description: "rotate needs a direction: cw or ccw")
        }
        var degrees = 45.0
        if rest.count > 1 {
            let text = rest[1].replacingOccurrences(of: "°", with: "").replacingOccurrences(of: "deg", with: "")
            guard let value = Double(text), value > 0, value <= 180 else {
                throw ParseError(description: "rotation must be in degrees, 1–180, such as 45")
            }
            degrees = value
            try expectEnd(Array(rest.dropFirst(2)), after: "rotate")
        }
        return .rotate(direction, degrees: degrees)
    }

    static func edgeSwipe(_ rest: [String]) throws(ParseError) -> Motion {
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

    static func expectEnd(_ words: [String], after: String) throws(ParseError) {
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

    static func slide(_ rest: [String]) throws(ParseError) -> Motion {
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
    }
}
