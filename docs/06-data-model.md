# 06 — Data Model & Persistence

## 1. Storage locations

| Item | Path |
|---|---|
| Config | `~/Library/Application Support/MagicTouch/config.json` |
| Backups | `~/Library/Application Support/MagicTouch/Backups/config-<ISO8601>.json`. The last 20 are kept, written before every migration and before each import |
| Recordings | `~/Library/Application Support/MagicTouch/Recordings/<name>.mtrec` |
| Diagnostics export | A user-chosen location: `MagicTouch-Diagnostics-<date>.zip` |
| UI prefs / enabled flag | `UserDefaults` (`com.magictouch.app`) |
| Import/export file | `*.magictouch`, the same JSON as config with `"kind": "ruleExport"`. UTType `com.magictouch.rules`, conforming to `public.json` |

**Writes** are atomic: write to a temp file, then `replaceItemAt`. Writes are debounced by 300 ms after edits.

**File watching:** `DispatchSource.makeFileSystemObjectSource` watches `config.json`. External edits are reloaded, validated, and published to the engine. This lets power users edit the JSON by hand.

## 2. Swift model (`ConfigModel`)

All types are `Codable`, `Sendable`, `Hashable` and `Identifiable` where relevant. IDs are `UUID`. Enums are encoded as discriminated unions keyed by `"type"`, with a custom Codable implementation.

```swift
public struct MagicTouchConfig: Codable, Sendable {
    public var schemaVersion: Int = 1
    public var settings: Settings
    public var zones: [Zone]
    public var profiles: [Profile]
    public var rules: [Rule]
}

public struct Zone: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var rect: NormRect           // x, y, width, height in 0…1, origin bottom-left
    public var color: HexColor          // "#FF9F0A"
    public var builtInPreset: ZonePreset?   // non-nil for presets; presets are editable copies but resettable
}
public struct NormRect: Codable, Sendable, Hashable { public var x, y, width, height: Double }
public enum ZonePreset: String, Codable, Sendable {
    case leftEdge, rightEdge, topEdge, bottomEdge, topLeft, topRight, bottomLeft, bottomRight, leftHalf, rightHalf, center
}

public struct Profile: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var scope: Scope
    public enum Scope: Codable, Sendable, Hashable {
        case global(exclude: [String])                 // bundle IDs
        case apps(include: [String])
        case disableIn(apps: [String])                 // "no gestures in these apps"
    }
}

public struct Rule: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var dryRun: Bool              // per-rule test mode
    public var profileID: UUID
    public var priority: Int             // default 0, range -10…10
    public var trigger: Trigger
    public var action: Action
    public var feedback: FeedbackOverride?   // nil = use global
    public var cooldownMs: Int           // default 0
    public var icon: String?             // SF Symbol override
    public var notes: String?
}

public struct Trigger: Codable, Sendable, Hashable {
    public var fingers: Int              // 1…5
    public var zoneID: UUID?             // nil = whole pad
    public var zoneMode: ZoneMode        // .start (default), .stay, .centroid
    public var gesture: Gesture
    public var thresholds: ThresholdOverrides?   // sparse; nil fields fall back to global
    public var claimEarly: Bool?         // nil = recognizer default
}

public enum Gesture: Codable, Sendable, Hashable {
    case tap
    case doubleTap
    case longPress(repeatIntervalMs: Int?)
    case swipe(direction: Direction)              // up/down/left/right/upLeft/upRight/downLeft/downRight
    case edgeSwipe(edge: Edge, direction: Direction)
    case slide(axis: Axis, invert: Bool)
    case pinch(direction: PinchDirection, continuous: Bool)   // in/out
    case rotate(direction: RotateDirection, continuous: Bool) // cw/ccw
    case tipTap(side: Side)                                    // left/right
}

public indirect enum Action: Codable, Sendable, Hashable {
    case none
    case mouseClick(button: MouseButton, count: Int, modifiers: [Modifier])
    case keyShortcut(keyCode: UInt16, modifiers: [Modifier], display: String)
    case systemKey(key: SystemKey, fine: Bool)
    case adjust(target: AdjustTarget, fine: Bool, invert: Bool)
    case stepped(increase: Action, decrease: Action)
    case system(command: SystemCommand)
    case openApp(bundleID: String, toggle: Bool)
    case openURL(url: URL)
    case openFile(path: String, withAppBundleID: String?)
    case shortcut(name: String)
    case appleScript(source: String)
    case shell(command: String, shell: String, timeoutSec: Int)
    case window(command: WindowCommand)
    case sequence(steps: [Action], delayMs: Int)
}

public struct Settings: Codable, Sendable, Hashable {
    public var thresholds: Thresholds            // all defaults from 04 §5.1
    public var launchAtLogin: Bool               // mirrored with SMAppService status
    public var showMenuBarIcon: Bool             // true; if false, reopen app to show settings
    public var showDockIcon: Bool                // false
    public var hud: HUDSettings                  // enabled, position, size, showDryRun, showErrors
    public var haptics: Bool                     // true
    public var sound: Bool                       // false
    public var palmRejection: Bool               // true
    public var ignoreAfterTypingMs: Int          // 0 (off)
    public var disabledDeviceIDs: [UInt64]
    public var globalDryRun: Bool                // false
    public var pauseShortcutName: String?        // KeyboardShortcuts name
    public var logLevel: LogLevel                // .info
}
```

## 3. Validation

`ConfigValidator.validate(config) -> [ValidationIssue]`. Rules with errors are **kept in the file**, but the engine skips them and the UI shows them with a red badge. The checks are:
- `fingers` is between 1 and 5.
- `zoneID` exists.
- `profileID` exists. If it does not, move the rule to the "Default" profile.
- The gesture is compatible with the finger count:
  - pinch and rotate need ≥ 2 fingers
  - tipTap needs ≥ 2 fingers
- A continuous gesture (slide, continuous pinch or rotate) must have an `adjust`, `stepped`, `systemKey` or `none` action. Other actions are allowed but run on every step, so this is a warning.
- Each zone rect lies within [0,1] and is at least 0.05 × 0.05.
- Shortcut or app references exist. This is a warning, checked lazily.

## 4. Versioning and migration

- `schemaVersion` is an integer. `ConfigMigrator` holds an ordered list of `(from: Int, migrate: (inout JSONObject) throws -> Void)` steps that operate on a raw `[String: Any]` / `JSONValue` tree before decoding.
- On load:
  1. If `schemaVersion < current`: back up, run the migrations in order, then save.
  2. If `schemaVersion > current` (the file came from a newer app): open **read-only**, show an issue ("Config created by a newer Magic Touch"), and do not overwrite it.
  3. If decoding fails: load the newest valid backup, show an issue, and keep the broken file as `config.broken-<date>.json`.
- **Unknown action or gesture types** decode to `.unsupported(raw: JSONValue)`. They round-trip unchanged and are shown as "Unsupported (requires newer version)".

## 5. Import and export

- **Export:** pick the rules to export, either all or a selection. The output includes the referenced zones and profiles, and IDs are kept.
- **Import:**
  1. Parse the file and run the security review sheet if it contains script or shell actions.
  2. Remap IDs that clash.
  3. Merge zones with the same name and rect.
  4. Ask "Add to existing" or "Replace all".
- Drag-and-drop of a `.magictouch` file onto the Rules list triggers import.

## 6. Example config

This is the Starter Pack subset from [01 §4](01-product.md#4-starter-pack-default-rules-on-first-run), together with the user's examples.

```json
{
  "schemaVersion": 1,
  "settings": {
    "thresholds": {
      "settleTime": 0.06, "tapMaxDuration": 0.2, "tapMaxMovement": 0.03,
      "doubleTapInterval": 0.3, "longPressDuration": 0.5,
      "swipeMinDistance": 0.12, "swipeMaxDuration": 0.8, "swipeDirectionRatio": 2.0,
      "swipeFireMode": "onThreshold", "slideActivation": 0.02, "slideStep": 0.04,
      "slideAcceleration": false, "pinchMinScale": 0.25, "rotateMinAngleDeg": 20,
      "edgeWidth": 0.05, "palmSizeThreshold": 1.6
    },
    "launchAtLogin": true, "showMenuBarIcon": true, "showDockIcon": false,
    "hud": { "enabled": true, "position": "bottom", "showDryRun": true, "showErrors": false },
    "haptics": true, "sound": false, "palmRejection": true, "ignoreAfterTypingMs": 0,
    "disabledDeviceIDs": [], "globalDryRun": false, "logLevel": "info"
  },
  "zones": [
    { "id": "6F1C…01", "name": "Right Edge", "rect": { "x": 0.8, "y": 0.0, "width": 0.2, "height": 1.0 }, "color": "#FF9F0A", "builtInPreset": "rightEdge" },
    { "id": "6F1C…02", "name": "Left Edge",  "rect": { "x": 0.0, "y": 0.0, "width": 0.2, "height": 1.0 }, "color": "#30D158", "builtInPreset": "leftEdge" },
    { "id": "6F1C…03", "name": "Top Edge",   "rect": { "x": 0.0, "y": 0.8, "width": 1.0, "height": 0.2 }, "color": "#64D2FF", "builtInPreset": "topEdge" }
  ],
  "profiles": [
    { "id": "A000…01", "name": "Default", "enabled": true, "scope": { "type": "global", "exclude": [] } }
  ],
  "rules": [
    {
      "id": "R…01", "name": "Middle Click", "enabled": true, "dryRun": false,
      "profileID": "A000…01", "priority": 0, "cooldownMs": 0,
      "trigger": { "fingers": 3, "zoneID": null, "zoneMode": "start", "gesture": { "type": "tap" } },
      "action": { "type": "mouseClick", "button": "middle", "count": 1, "modifiers": [] }
    },
    {
      "id": "R…02", "name": "Volume Strip", "enabled": true, "dryRun": false,
      "profileID": "A000…01", "priority": 0, "cooldownMs": 0,
      "trigger": { "fingers": 2, "zoneID": "6F1C…01", "zoneMode": "start",
                   "gesture": { "type": "slide", "axis": "vertical", "invert": false },
                   "thresholds": { "slideStep": 0.04 } },
      "action": { "type": "adjust", "target": "volume", "fine": false, "invert": false }
    },
    {
      "id": "R…03", "name": "Launch Terminal", "enabled": false, "dryRun": false,
      "profileID": "A000…01", "priority": 0, "cooldownMs": 0,
      "trigger": { "fingers": 2, "zoneID": "6F1C…02", "zoneMode": "start",
                   "gesture": { "type": "swipe", "direction": "up" } },
      "action": { "type": "openApp", "bundleID": "com.apple.Terminal", "toggle": true }
    },
    {
      "id": "R…04", "name": "Mission Control", "enabled": false, "dryRun": false,
      "profileID": "A000…01", "priority": 0, "cooldownMs": 0,
      "trigger": { "fingers": 4, "zoneID": null, "zoneMode": "start",
                   "gesture": { "type": "swipe", "direction": "up" } },
      "action": { "type": "system", "command": "missionControl" }
    }
  ]
}
```

(IDs are shortened here. Real files use full UUIDs.)

## 7. JSON Schema

The repo ships `Schema/magictouch-config.schema.json` (JSON Schema draft 2020-12). It is generated by hand from the types above and validated in tests: every fixture config must validate against it. Editors such as VS Code can then offer autocomplete when users edit the config by hand.
