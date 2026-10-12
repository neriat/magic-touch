import Foundation

/// A trigger and an action, plus a name, an enabled flag and a profile (docs/06 §2).
public struct Rule: Codable, Sendable, Identifiable, Hashable {
    /// The rule ID.
    public var id: UUID
    /// The display name.
    public var name: String
    /// Whether the rule runs.
    public var enabled: Bool
    /// Per-rule test mode: recognize and log, but do not run the action.
    public var dryRun: Bool
    /// The profile the rule belongs to.
    public var profileID: UUID
    /// Explicit priority, -10…10. Higher wins arbitration (docs/04 §6.1).
    public var priority: Int
    /// What the user does.
    public var trigger: Trigger
    /// What happens.
    public var action: Action
    /// Feedback overrides. `nil` uses the global settings.
    public var feedback: FeedbackOverride?
    /// The minimum time between two firings, in milliseconds.
    public var cooldownMs: Int
    /// An SF Symbol that overrides the action's icon.
    public var icon: String?
    /// Free-form notes.
    public var notes: String?

    /// Creates a rule.
    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        dryRun: Bool = false,
        profileID: UUID,
        priority: Int = 0,
        trigger: Trigger,
        action: Action = .none,
        feedback: FeedbackOverride? = nil,
        cooldownMs: Int = 0,
        icon: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.dryRun = dryRun
        self.profileID = profileID
        self.priority = priority
        self.trigger = trigger
        self.action = action
        self.feedback = feedback
        self.cooldownMs = cooldownMs
        self.icon = icon
        self.notes = notes
    }
}

/// Finger count, plus zone and zone mode, plus gesture, plus optional threshold overrides.
public struct Trigger: Codable, Sendable, Hashable {
    /// The number of fingers, 1…5.
    public var fingers: Int
    /// The zone. `nil` means the Whole Pad.
    public var zoneID: UUID?
    /// How the zone is matched.
    public var zoneMode: ZoneMode
    /// The gesture.
    public var gesture: Gesture
    /// Sparse threshold overrides. `nil` fields fall back to the global thresholds.
    public var thresholds: ThresholdOverrides?
    /// Claim the session as soon as the fingers settle. `nil` uses the recognizer's default.
    public var claimEarly: Bool?

    /// Creates a trigger.
    public init(
        fingers: Int,
        zoneID: UUID? = nil,
        zoneMode: ZoneMode = .start,
        gesture: Gesture,
        thresholds: ThresholdOverrides? = nil,
        claimEarly: Bool? = nil
    ) {
        self.fingers = fingers
        self.zoneID = zoneID
        self.zoneMode = zoneMode
        self.gesture = gesture
        self.thresholds = thresholds
        self.claimEarly = claimEarly
    }

    private enum CodingKeys: String, CodingKey {
        case fingers, zoneID, zoneMode, gesture, thresholds, claimEarly
    }

    /// Decodes a trigger. A missing `zoneMode` means `.start`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fingers = try container.decode(Int.self, forKey: .fingers)
        zoneID = try container.decodeIfPresent(UUID.self, forKey: .zoneID)
        zoneMode = try container.decodeIfPresent(ZoneMode.self, forKey: .zoneMode) ?? .start
        gesture = try container.decode(Gesture.self, forKey: .gesture)
        thresholds = try container.decodeIfPresent(ThresholdOverrides.self, forKey: .thresholds)
        claimEarly = try container.decodeIfPresent(Bool.self, forKey: .claimEarly)
    }
}

/// How a trigger's zone is matched (docs/04 §4).
public enum ZoneMode: String, Codable, Sendable, Hashable, CaseIterable {
    /// Every contact started inside the zone. Movement may leave it.
    case start
    /// Every contact stays inside the zone for the whole session.
    case stay
    /// The centroid is inside the zone when the fingers settle.
    case centroid
}

/// Per-rule feedback overrides. `nil` fields inherit the global setting.
public struct FeedbackOverride: Codable, Sendable, Hashable {
    /// Show the HUD.
    public var hud: Bool?
    /// Haptic feedback.
    public var haptic: Bool?
    /// Play a sound.
    public var sound: Bool?

    /// Creates overrides.
    public init(hud: Bool? = nil, haptic: Bool? = nil, sound: Bool? = nil) {
        self.hud = hud
        self.haptic = haptic
        self.sound = sound
    }
}

/// The whole configuration file (docs/06 §2).
public struct MagicTouchConfig: Codable, Sendable, Hashable {
    /// The schema version this build reads and writes.
    public static let currentSchemaVersion = 1

    /// The file's schema version.
    public var schemaVersion: Int
    /// App-wide settings.
    public var settings: Settings
    /// The zones.
    public var zones: [Zone]
    /// The profiles.
    public var profiles: [Profile]
    /// The rules.
    public var rules: [Rule]

    /// Creates a config.
    public init(
        schemaVersion: Int = MagicTouchConfig.currentSchemaVersion,
        settings: Settings = Settings(),
        zones: [Zone] = [],
        profiles: [Profile] = [],
        rules: [Rule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.zones = zones
        self.profiles = profiles
        self.rules = rules
    }
}
