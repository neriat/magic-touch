import ConfigModel

/// Decides which feedback (HUD, haptic, sound) a fired rule gets (docs/05 §3).
///
/// Volume, brightness and keyboard-backlight keys already make macOS show its own HUD, so the
/// Magic Touch HUD is skipped for them by default. A rule's `feedback` override always wins.
public enum FeedbackPolicy {
    /// The feedback a rule gets once global settings, the action and the rule's override are combined.
    public struct Effective: Sendable, Hashable {
        /// Show the Magic Touch HUD.
        public var hud: Bool
        /// Play a haptic tick.
        public var haptic: Bool
        /// Play a sound.
        public var sound: Bool

        /// Creates a feedback decision.
        public init(hud: Bool, haptic: Bool, sound: Bool) {
            self.hud = hud
            self.haptic = haptic
            self.sound = sound
        }
    }

    /// Whether running `action` makes macOS show its own on-screen HUD.
    public static func showsSystemHUD(_ action: Action) -> Bool {
        switch action {
        case .systemKey(let key, _):
            switch key {
            case .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown, .keyboardBacklightUp,
                .keyboardBacklightDown:
                return true
            default:
                return false
            }
        case .adjust(let target, _, _):
            switch target {
            case .volume, .brightness, .keyboardBacklight: return true
            default: return false
            }
        case .stepped(let increase, let decrease):
            return showsSystemHUD(increase) && showsSystemHUD(decrease)
        case .sequence(let steps, _):
            return !steps.isEmpty && steps.allSatisfy(showsSystemHUD)
        default:
            return false
        }
    }

    /// The feedback for a rule with `action` and `override`, given the global `settings`.
    public static func effective(settings: Settings, override: FeedbackOverride?, action: Action?) -> Effective {
        let defaultHUD = settings.hud.enabled && !(action.map(showsSystemHUD) ?? false)
        return Effective(
            hud: override?.hud ?? defaultHUD,
            haptic: override?.haptic ?? settings.haptics,
            sound: override?.sound ?? settings.sound)
    }
}
