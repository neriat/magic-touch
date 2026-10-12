import ConfigModel
import CoreFoundation

/// Reads the built-in trackpad gesture settings (docs/09 §4). Magic Touch never writes them.
///
/// The values come from `com.apple.AppleMultitouchTrackpad` (built-in trackpad) and
/// `com.apple.driver.AppleBluetoothMultitouch.trackpad` (Magic Trackpad). A key that neither
/// domain has means the user never changed it, so the macOS default applies.
public enum SystemGestureReader {
    private static let domains = [
        "com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad",
    ]

    private static let pointAndClick = "System Settings ▸ Trackpad ▸ Point & Click"
    private static let scrollAndZoom = "System Settings ▸ Trackpad ▸ Scroll & Zoom"
    private static let moreGestures = "System Settings ▸ Trackpad ▸ More Gestures"
    private static let threeFingerDragPath =
        "System Settings ▸ Accessibility ▸ Pointer Control ▸ Trackpad Options ▸ Use trackpad for dragging"

    /// One row of the table in docs/09 §4.
    private struct Entry: Sendable {
        let key: String
        let title: String
        let fingers: Int
        let kind: SystemGesture.Kind
        let suppressible: Bool
        let settingsPath: String
        /// The macOS default when the key is missing.
        let defaultValue: Int
        /// Whether a value means "on".
        let isOn: @Sendable (Int) -> Bool
    }

    private static let table: [Entry] = [
        Entry(
            key: "TrackpadThreeFingerTapGesture", title: "Look up & data detectors (tap with three fingers)",
            fingers: 3,
            kind: .tap, suppressible: false, settingsPath: pointAndClick, defaultValue: 0, isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadThreeFingerDrag", title: "Three-finger drag", fingers: 3, kind: .drag, suppressible: false,
            settingsPath: threeFingerDragPath, defaultValue: 0, isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadThreeFingerHorizSwipeGesture",
            title: "Swipe between pages or full-screen apps (three fingers)",
            fingers: 3, kind: .swipeHorizontal, suppressible: false, settingsPath: moreGestures, defaultValue: 0,
            isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadThreeFingerVertSwipeGesture", title: "Mission Control / App Exposé (three-finger swipe)",
            fingers: 3, kind: .swipeVertical, suppressible: false, settingsPath: moreGestures, defaultValue: 0,
            isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadFourFingerHorizSwipeGesture", title: "Swipe between full-screen apps (four fingers)",
            fingers: 4, kind: .swipeHorizontal, suppressible: false, settingsPath: moreGestures, defaultValue: 2,
            isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadFourFingerVertSwipeGesture", title: "Mission Control / App Exposé (four-finger swipe)",
            fingers: 4, kind: .swipeVertical, suppressible: false, settingsPath: moreGestures, defaultValue: 2,
            isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadFourFingerPinchGesture", title: "Launchpad / Show Desktop (four-finger pinch)", fingers: 4,
            kind: .pinch, suppressible: false, settingsPath: moreGestures, defaultValue: 2, isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadFiveFingerPinchGesture", title: "Launchpad / Show Desktop (five-finger pinch)", fingers: 5,
            kind: .pinch, suppressible: false, settingsPath: moreGestures, defaultValue: 2, isOn: { $0 == 2 }),
        Entry(
            key: "TrackpadTwoFingerFromRightEdgeSwipeGesture",
            title: "Notification Center (two fingers from the right edge)",
            fingers: 2, kind: .edgeSwipeFromRight, suppressible: false, settingsPath: moreGestures, defaultValue: 3,
            isOn: { $0 == 3 }),
        Entry(
            key: "TrackpadTwoFingerDoubleTapGesture", title: "Smart zoom (double-tap with two fingers)", fingers: 2,
            kind: .doubleTap, suppressible: false, settingsPath: scrollAndZoom, defaultValue: 1, isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadRightClick", title: "Secondary click (click or tap with two fingers)", fingers: 2, kind: .tap,
            suppressible: true, settingsPath: pointAndClick, defaultValue: 1, isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadCornerSecondaryClick", title: "Secondary click (click in a corner)", fingers: 1,
            kind: .cornerClick, suppressible: true, settingsPath: pointAndClick, defaultValue: 0, isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadPinch", title: "Zoom in or out (pinch with two fingers)", fingers: 2, kind: .pinch,
            suppressible: true, settingsPath: scrollAndZoom, defaultValue: 1, isOn: { $0 != 0 }),
        Entry(
            key: "TrackpadRotate", title: "Rotate (two fingers)", fingers: 2, kind: .rotate, suppressible: true,
            settingsPath: scrollAndZoom, defaultValue: 1, isOn: { $0 != 0 }),
        Entry(
            key: "Clicking", title: "Tap to click (one finger)", fingers: 1, kind: .tap, suppressible: true,
            settingsPath: pointAndClick, defaultValue: 0, isOn: { $0 != 0 }),
    ]

    /// The value of `key`, from the built-in or the Bluetooth trackpad domain.
    public static func value(_ key: String) -> Int? {
        for domain in domains {
            if let number = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Int { return number }
        }
        return nil
    }

    /// The built-in gestures with the user's current settings.
    public static func read() -> [SystemGesture] {
        gestures(values: value)
    }

    /// The built-in gestures for the given preference values (`nil` = never changed). Pure, so
    /// tests can feed it any settings.
    public static func gestures(values: (String) -> Int?) -> [SystemGesture] {
        table.map { entry in
            SystemGesture(
                id: entry.key, title: entry.title, enabled: entry.isOn(values(entry.key) ?? entry.defaultValue),
                fingers: entry.fingers, kind: entry.kind, suppressible: entry.suppressible,
                settingsPath: entry.settingsPath)
        }
    }

    /// Whether "Look up" is set to a three-finger tap.
    public static var threeFingerTapLookUp: Bool { value("TrackpadThreeFingerTapGesture") == 2 }
}
