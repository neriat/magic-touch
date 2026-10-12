/// A built-in macOS trackpad gesture that may collide with a Magic Touch rule (docs/09 §4).
///
/// `SystemGestureReader` (in `SystemIntegration`) reads the user's settings into this type;
/// `ConflictAnalyzer` (in `ConfigStore`) compares rules against it. A value type here, so the
/// analysis and its tests need no system access.
public struct SystemGesture: Sendable, Hashable, Codable, Identifiable {
    /// What the built-in gesture does with the fingers.
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        /// A tap (Look up, tap to click, secondary click).
        case tap
        /// A double-tap (smart zoom).
        case doubleTap
        /// A swipe up or down.
        case swipeVertical
        /// A swipe left or right.
        case swipeHorizontal
        /// Dragging with the fingers (three-finger drag): any movement.
        case drag
        /// A pinch.
        case pinch
        /// A rotation.
        case rotate
        /// A swipe in from the right edge (Notification Center).
        case edgeSwipeFromRight
        /// A click in a corner (secondary click); no rule duplicates it.
        case cornerClick
    }

    /// The preference key.
    public var id: String
    /// What it does, as System Settings names it.
    public var title: String
    /// Whether it is on.
    public var enabled: Bool
    /// Its finger count.
    public var fingers: Int
    /// What the fingers do.
    public var kind: Kind
    /// Whether Magic Touch can suppress it while a rule owns the session (app-level gestures and
    /// tap-to-click clicks). Dock-level gestures (Mission Control, Spaces, Launchpad, Notification
    /// Center) and Look up cannot be suppressed.
    public var suppressible: Bool
    /// Where to turn it off, such as "System Settings ▸ Trackpad ▸ More Gestures".
    public var settingsPath: String

    /// Creates a description.
    public init(
        id: String, title: String, enabled: Bool, fingers: Int, kind: Kind, suppressible: Bool, settingsPath: String
    ) {
        self.id = id
        self.title = title
        self.enabled = enabled
        self.fingers = fingers
        self.kind = kind
        self.suppressible = suppressible
        self.settingsPath = settingsPath
    }
}
