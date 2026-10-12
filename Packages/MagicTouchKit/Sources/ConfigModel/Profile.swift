import Foundation

/// A group of rules with a scope: global, or specific apps (docs/04 §8, docs/06 §2).
public struct Profile: Codable, Sendable, Identifiable, Hashable {
    /// The profile ID.
    public var id: UUID
    /// The display name.
    public var name: String
    /// Whether the profile's rules run.
    public var enabled: Bool
    /// Where the profile applies.
    public var scope: Scope

    /// Where a profile applies. Encoded as a discriminated union keyed by `"type"`.
    public enum Scope: Codable, Sendable, Hashable {
        /// Every app except the listed bundle IDs.
        case global(exclude: [String])
        /// Only the listed bundle IDs.
        case apps(include: [String])
        /// No gestures at all in the listed bundle IDs ("Disable all gestures in these apps").
        case disableIn(apps: [String])

        /// Decodes the scope from its `"type"` key.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: AnyCodingKey.self)
            let type = try container.decode(String.self, forKey: "type")
            switch type {
            case "global":
                self = .global(exclude: try container.decodeIfPresent([String].self, forKey: "exclude") ?? [])
            case "apps": self = .apps(include: try container.decode([String].self, forKey: "include"))
            case "disableIn": self = .disableIn(apps: try container.decode([String].self, forKey: "apps"))
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: "type", in: container, debugDescription: "Unknown profile scope \(type)")
            }
        }

        /// Encodes the scope with its `"type"` key.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: AnyCodingKey.self)
            switch self {
            case .global(let exclude):
                try container.encode("global", forKey: "type")
                try container.encode(exclude, forKey: "exclude")
            case .apps(let include):
                try container.encode("apps", forKey: "type")
                try container.encode(include, forKey: "include")
            case .disableIn(let apps):
                try container.encode("disableIn", forKey: "type")
                try container.encode(apps, forKey: "apps")
            }
        }

        /// Whether the scope names specific apps (it scores higher in arbitration, docs/04 §6.1).
        public var isAppSpecific: Bool {
            if case .apps = self { return true }
            return false
        }
    }

    /// Creates a profile.
    public init(id: UUID = UUID(), name: String, enabled: Bool = true, scope: Scope = .global(exclude: [])) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.scope = scope
    }
}
