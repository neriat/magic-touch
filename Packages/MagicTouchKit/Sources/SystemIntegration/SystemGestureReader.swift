import CoreFoundation

/// A built-in trackpad gesture that may collide with a Magic Touch rule (docs/09 §4).
public struct SystemGesture: Sendable, Hashable, Codable {
    /// The preference key.
    public var id: String
    /// What it does.
    public var title: String
    /// Whether it is on.
    public var enabled: Bool
    /// Its finger count.
    public var fingers: Int
    /// The gesture kind: `tap`, `swipeVertical`, `swipeHorizontal`, `drag`.
    public var gestureKind: String
    /// Whether Magic Touch can suppress it (Dock gestures cannot be).
    public var suppressible: Bool
}

/// Reads the built-in trackpad gesture settings (docs/09 §4). Magic Touch never writes them.
///
/// M3 reads the gestures that collide with the Starter Pack and the e2e cases; the full table
/// and `ConflictAnalyzer` arrive in M4.
public enum SystemGestureReader {
    private static let domains = [
        "com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad",
    ]

    /// The value of `key`, from the built-in or the Bluetooth trackpad domain.
    public static func value(_ key: String) -> Int? {
        for domain in domains {
            if let number = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Int { return number }
        }
        return nil
    }

    /// The gestures this build knows about.
    public static func read() -> [SystemGesture] {
        [
            SystemGesture(
                id: "TrackpadThreeFingerTapGesture", title: "Look up & data detectors (tap with three fingers)",
                enabled: value("TrackpadThreeFingerTapGesture") == 2, fingers: 3, gestureKind: "tap", suppressible: true
            ),
            SystemGesture(
                id: "TrackpadThreeFingerDrag", title: "Three-finger drag",
                enabled: value("TrackpadThreeFingerDrag") == 1,
                fingers: 3, gestureKind: "drag", suppressible: false),
            SystemGesture(
                id: "TrackpadFourFingerVertSwipeGesture",
                title: "Mission Control / App Exposé (four-finger swipe up/down)",
                enabled: value("TrackpadFourFingerVertSwipeGesture") == 2, fingers: 4, gestureKind: "swipeVertical",
                suppressible: false),
            SystemGesture(
                id: "TrackpadFourFingerHorizSwipeGesture", title: "Swipe between full-screen apps (four fingers)",
                enabled: value("TrackpadFourFingerHorizSwipeGesture") == 2, fingers: 4, gestureKind: "swipeHorizontal",
                suppressible: false),
            SystemGesture(
                id: "TrackpadThreeFingerVertSwipeGesture",
                title: "Mission Control / App Exposé (three-finger swipe up/down)",
                enabled: value("TrackpadThreeFingerVertSwipeGesture") == 2, fingers: 3, gestureKind: "swipeVertical",
                suppressible: false),
            SystemGesture(
                id: "TrackpadThreeFingerHorizSwipeGesture", title: "Swipe between pages or apps (three fingers)",
                enabled: (value("TrackpadThreeFingerHorizSwipeGesture") ?? 0) != 0, fingers: 3,
                gestureKind: "swipeHorizontal", suppressible: false),
        ]
    }

    /// Whether "Look up" is set to a three-finger tap.
    public static var threeFingerTapLookUp: Bool { value("TrackpadThreeFingerTapGesture") == 2 }
}
