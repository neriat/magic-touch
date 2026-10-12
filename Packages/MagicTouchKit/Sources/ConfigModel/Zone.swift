import Foundation

/// A normalized rectangle on the trackpad: x, y, width and height in 0…1 with the origin at the
/// bottom-left, the same convention as touch positions (docs/03 §4).
public struct NormRect: Codable, Sendable, Hashable {
    /// The left edge.
    public var x: Double
    /// The bottom edge.
    public var y: Double
    /// The width.
    public var width: Double
    /// The height.
    public var height: Double

    /// Creates a rectangle.
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The whole pad.
    public static let unit = NormRect(x: 0, y: 0, width: 1, height: 1)

    /// The right edge (`x + width`).
    public var maxX: Double { x + width }
    /// The top edge (`y + height`).
    public var maxY: Double { y + height }
    /// `width × height`, as a fraction of the pad.
    public var area: Double { max(0, width) * max(0, height) }

    /// Whether `point` lies inside the rectangle.
    ///
    /// Boundaries are inclusive at the start and exclusive at the end (docs/11 §3). An edge that
    /// lies on the pad's border is open-ended instead, because real contacts at the border can
    /// read slightly outside 0…1 (docs/03 §8). So the Right Edge zone contains `x = 1.02`.
    public func contains(x px: Double, y py: Double) -> Bool {
        let insideX = (x <= 0 || px >= x) && (maxX >= 1 || px < maxX)
        let insideY = (y <= 0 || py >= y) && (maxY >= 1 || py < maxY)
        return insideX && insideY
    }
}

/// A color stored as a hex string such as `"#FF9F0A"`.
public struct HexColor: Codable, Sendable, Hashable, ExpressibleByStringLiteral {
    /// The hex string, including the leading `#`.
    public var hex: String

    /// Creates a color from a hex string.
    public init(_ hex: String) {
        self.hex = hex
    }

    /// Creates a color from a string literal.
    public init(stringLiteral value: String) {
        hex = value
    }

    /// Decodes the color from a string.
    public init(from decoder: any Decoder) throws {
        hex = try decoder.singleValueContainer().decode(String.self)
    }

    /// Encodes the color as a string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }

    /// The red, green and blue components in 0…1, or `nil` if the string is not `#RRGGBB`.
    public var components: (red: Double, green: Double, blue: Double)? {  // swiftlint:disable:this large_tuple
        var digits = hex
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255
        )
    }
}

/// The built-in zone presets (docs/01 US-03).
public enum ZonePreset: String, Codable, Sendable, CaseIterable {
    /// The left 20%.
    case leftEdge
    /// The right 20%.
    case rightEdge
    /// The top 20%.
    case topEdge
    /// The bottom 20%.
    case bottomEdge
    /// The top-left 25% × 25% corner.
    case topLeft
    /// The top-right 25% × 25% corner.
    case topRight
    /// The bottom-left 25% × 25% corner.
    case bottomLeft
    /// The bottom-right 25% × 25% corner.
    case bottomRight
    /// The left half.
    case leftHalf
    /// The right half.
    case rightHalf
    /// The middle 50% × 50%.
    case center

    /// The preset's default rectangle.
    public var rect: NormRect {
        switch self {
        case .leftEdge: NormRect(x: 0, y: 0, width: 0.2, height: 1)
        case .rightEdge: NormRect(x: 0.8, y: 0, width: 0.2, height: 1)
        case .topEdge: NormRect(x: 0, y: 0.8, width: 1, height: 0.2)
        case .bottomEdge: NormRect(x: 0, y: 0, width: 1, height: 0.2)
        case .topLeft: NormRect(x: 0, y: 0.75, width: 0.25, height: 0.25)
        case .topRight: NormRect(x: 0.75, y: 0.75, width: 0.25, height: 0.25)
        case .bottomLeft: NormRect(x: 0, y: 0, width: 0.25, height: 0.25)
        case .bottomRight: NormRect(x: 0.75, y: 0, width: 0.25, height: 0.25)
        case .leftHalf: NormRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: NormRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .center: NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        }
    }

    /// The preset's default name.
    public var defaultName: String {
        switch self {
        case .leftEdge: "Left Edge"
        case .rightEdge: "Right Edge"
        case .topEdge: "Top Edge"
        case .bottomEdge: "Bottom Edge"
        case .topLeft: "Top-Left Corner"
        case .topRight: "Top-Right Corner"
        case .bottomLeft: "Bottom-Left Corner"
        case .bottomRight: "Bottom-Right Corner"
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .center: "Center"
        }
    }

    /// The preset's default color.
    public var defaultColor: HexColor {
        switch self {
        case .leftEdge: "#30D158"
        case .rightEdge: "#FF9F0A"
        case .topEdge: "#64D2FF"
        case .bottomEdge: "#BF5AF2"
        case .topLeft: "#FF375F"
        case .topRight: "#FFD60A"
        case .bottomLeft: "#5E5CE6"
        case .bottomRight: "#66D4CF"
        case .leftHalf: "#32ADE6"
        case .rightHalf: "#FF6482"
        case .center: "#AC8E68"
        }
    }
}

/// A named, normalized rectangle on the trackpad (docs/06 §2).
public struct Zone: Codable, Sendable, Identifiable, Hashable {
    /// The zone ID.
    public var id: UUID
    /// The display name, such as "Right Edge".
    public var name: String
    /// The rectangle, origin bottom-left.
    public var rect: NormRect
    /// The display color.
    public var color: HexColor
    /// Non-nil for presets. Presets are editable copies that can be reset.
    public var builtInPreset: ZonePreset?

    /// Creates a zone.
    public init(id: UUID = UUID(), name: String, rect: NormRect, color: HexColor, builtInPreset: ZonePreset? = nil) {
        self.id = id
        self.name = name
        self.rect = rect
        self.color = color
        self.builtInPreset = builtInPreset
    }

    /// Creates a zone from a preset with its default name, rectangle and color.
    public static func preset(_ preset: ZonePreset, id: UUID = UUID()) -> Zone {
        Zone(id: id, name: preset.defaultName, rect: preset.rect, color: preset.defaultColor, builtInPreset: preset)
    }
}
