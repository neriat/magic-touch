# 06 — Data Model & Persistence

## 1. Storage locations

| Item | Path |
|---|---|
| Config | `~/Library/Application Support/MagicTouch/config.json` |
| Backups | `~/Library/Application Support/MagicTouch/Backups/config-<ISO8601>.json`. The last 20 are kept, written before every migration and before each import, and (since M3) whenever a new valid config loads |
| Recordings | Wherever `mtctl dump --record <path>` writes them ([13 §10](13-cli-and-verification.md#10-recording-format-mtrec)) |
| Diagnostics export | A user-chosen location: `MagicTouch-Diagnostics-<date>.zip` |
| UI prefs / enabled flag | `UserDefaults` (`com.magictouch.app`) |
| Import/export file | `*.magictouch`, the same JSON as config with `"kind": "ruleExport"`. UTType `com.magictouch.rules`, conforming to `public.json` |

**Writes** are atomic: write to a temp file, then `replaceItemAt`. The app writes the config when creating the default file, when migrating, and — since Phase 2 G1 — when the user saves an edit in the editor window ([§1.2](#12-editing-in-the-app-phase-2-g1)): rules, zones (G2), profiles, settings, imports and Reset Magic Touch (G5). Each GUI save is an explicit user action, is backed up first, and changes only what it touches. Nothing else ever rewrites a file the user edited.

**File watching:** `DispatchSource.makeFileSystemObjectSource` watches `config.json`. It handles editors that save through rename-and-replace by re-arming the watch on `.delete`/`.rename`. External edits are reloaded within 1 s, validated, logged (`CONFIG Reloaded …`) and published to the engine. If the new file is invalid, the last valid rule set stays active, and an issue is raised.

## 1.1 `config.json` is the v1.0 user interface

In v1.0, users define every rule by editing `config.json`. The file format is therefore designed for **hand-editing** first:

- **IDs are optional.** Rules, zones and profiles may omit `id`. The loader assigns an in-memory ID derived from the name (UUID v5 of `"rule:" + name`), so IDs stay stable across reloads. Names must be unique within their kind. `mtctl validate` reports duplicates.
- **References by name.**
  - `"zone": "Right Edge"` refers to a zone by name, or to a preset by its name or key (`"rightEdge"`). `"zoneID"` with a UUID is also accepted.
  - `"profile": "Safari"` refers to a profile by name. It defaults to `"Default"`, which always exists implicitly.
- **Readable shortcuts.**
  - `{"type": "keyShortcut", "keys": "cmd+shift+t"}` is parsed into `keyCode`, `modifiers` and `display`.
  - Modifier names: `cmd`, `opt`/`alt`, `ctrl`, `shift`, `fn`.
  - Keys: letters, digits, `f1`–`f20`, `left`/`right`/`up`/`down`, `space`, `tab`, `return`, `escape`, `delete`, `home`, `end`, `pageup`, `pagedown`, and punctuation by character.
- **Short forms for common fields.** Defaults fill in what is missing: `"enabled": true`, `"dryRun": false`, `"priority": 0`, `"cooldownMs": 0`, `"zoneMode": "start"`, `"count": 1`, `"modifiers": []`, `"toggle": false`, `"fine": false`, `"invert": false`.
- **Omitted settings** take their documented defaults. A minimal valid config is `{"schemaVersion": 1, "rules": []}`.
- **`"$schema"`** points to the published schema URL, so editors such as VS Code autocomplete and validate while the user types.
- **JSON only.** There are no comments. The repo ships `config.example.jsonc`, a fully commented example of every gesture and action, as a reference.

A minimal hand-written rule:
```json
{
  "$schema": "https://neriat.github.io/magic-touch/schema/v1.json",
  "schemaVersion": 1,
  "rules": [
    { "name": "Middle Click", "trigger": { "fingers": 3, "gesture": { "type": "tap" } },
      "action": { "type": "mouseClick", "button": "middle" } },
    { "name": "Launch Terminal", "trigger": { "fingers": 2, "zone": "Left Edge", "gesture": { "type": "swipe", "direction": "up" } },
      "action": { "type": "openApp", "bundleID": "com.apple.Terminal" } },
    { "name": "Close Tab", "trigger": { "fingers": 3, "zone": "Top Edge", "gesture": { "type": "swipe", "direction": "down" } },
      "action": { "type": "keyShortcut", "keys": "cmd+w" } }
  ]
}
```

`mtctl validate` ([13 §2](13-cli-and-verification.md#2-commands)) is the companion tool. It checks the file and explains each problem with the rule name and JSON path. The verbose form with explicit IDs, shown in §6, is also valid. It is what the app writes for the default config.

## 1.2 Editing in the app (Phase 2, G1)

The rule editor window ([07 §3](07-ui-ux.md#3-main-window)) and hand-editing coexist. The file stays the source of truth; the GUI is one more editor of it.

- **Each edit starts from the file on disk.** The editor re-reads `config.json`, applies the one change (a rule's field, enable, delete, duplicate, reorder, move to a profile, a new rule, the Starter Pack, a zone's rectangle), validates the result with the loader, and writes it. A text-editor save a moment earlier is never lost. `ConfigStore.saveEdit` refuses to write when the file changed between the read and the write.
- **Invalid edits are never written.** If the change would make any rule fail to load (for example a pinch with one finger, an empty shell command, a duplicate name), the edit is refused, the file is untouched, and the editor shows why. A file that is not usable at all (not JSON, wrong shape, newer schema) is shown as an error and cannot be edited until it is fixed by hand.
- **Backups.** Before each write, the file as it is is backed up to `Backups/` (deduplicated against the newest backup), then the new file is written atomically and reloaded at once, so the runtime and `mtctl` see it immediately.
- **Minimal diffs.** The editor parses the file with byte positions and splices only the text of the array element it changes. Untouched rules, zones and profiles, `"$schema"`, settings, unknown keys, invalid rules, unknown action types and the user's formatting stay byte for byte. A changed rule keeps its key order and its one-line or multi-line layout; within it only the changed parts are rewritten:
  - unchanged triggers and actions keep their raw JSON (names, `"keys"`, short forms such as `"gesture": "tap"`)
  - zones and profiles stay referenced the way the rule referenced them (`"zone": "Right Edge"` or `"zoneID"`, `"profile"` or `"profileID"`); a preset the file never declares is written by name
  - changed shortcuts are written as `"keys": "cmd+shift+t"`; defaults (`"enabled": true`, `"count": 1`, …) are left out unless the rule already had the key
- **IDs don't churn.** A rule without an `"id"` never gets one; renaming it changes its name-derived ID, as it would for a hand edit. A rule with an explicit `"id"` keeps it. New rules follow the file's style: no IDs and names in a hand-written file, IDs in the verbose default config.
- **Undo** (⌘Z) restores the previous file, only while the file still holds the editor's last write; after an external edit the undo history is dropped with a message.
- **Live updates.** Edits made in a text editor update the open window within the usual reload time.
- **Zones (G2).** The Zones screen edits the `"zones"` array the same way: a new zone is appended (`name`, `rect`, `color`, plus an `"id"` only when most declared zones have one); a moved, resized, recolored or renamed zone rewrites only its own element; a preset declared by key (`"rightEdge"`) or referenced by rules without being declared is written as an object with `"builtInPreset"` the first time it is edited, so it stays a preset (Reset Preset puts its default `rect` back). Values are rounded to 3 decimals.
  - **Renaming** a zone rewrites the rules that use it, valid or not: `"zone"` names that match the old name, and `"zoneID"`s when the zone has no explicit `"id"` (its name-derived ID changes). Rules that name a preset by key keep working unchanged.
  - **Deleting** a zone that rules use needs a choice: the rules move to the whole pad (`"zone"` removed, or `"zoneID": null`) or to another zone (by ID if the rule used IDs and the zone is declared, else by name). Without a choice the delete is refused, so no rule is left pointing at a missing zone.
  - **Refused zone edits:** a rectangle outside 0…1 or under 5% × 5%; a name that is empty, "Whole Pad", another zone's name, or a preset's name or key for a zone that is not that preset (it would shadow the preset). An edit after which the loader would drop a zone is refused like a rule error.
- **Profiles (G5).** The Profiles screen edits the `"profiles"` array the same way (`ProfileEdits`). A new profile is appended (`name`, `scope`, plus an `"id"` only when most declared profiles have one); a changed profile rewrites only its own element and keeps its keys (`"enabled"` is written only when it is false or was already there; a global scope without exceptions is `{"type": "global"}` unless the file wrote `"exclude"`).
  - **Renaming** rewrites every rule (valid or not) that names the profile (`"profile"`, case-insensitive) and, when the profile has no explicit `"id"`, every `"profileID"` that used its name-derived ID.
  - **Deleting** needs a choice when the profile has rules: move them to another profile (by name, or by ID when the rule used `"profileID"`; moving to Default removes `"profile"`), or delete them with it.
  - **Default** always exists: it can't be renamed or deleted, and the first change to it (a switch, a scope) declares it in `"profiles"`.
  - Refused: an empty name or another profile's name, and any edit after which the loader would drop a profile.
- **Settings (G5).** The Settings screen edits members of the `"settings"` object in place (`ConfigDocument.setValue/removeValue`, `SettingsEdits`): only the members whose value changes are written; a setting the file doesn't mention is added next to the others (a missing `"settings"` object goes after `"schemaVersion"`), one-per-line objects stay one-per-line, and a member set back to a value is rewritten, not removed. **Reset All to Defaults** on the Gestures pane removes `thresholds`, `palmRejection` and `ignoreAfterTypingMs`; an object left empty is removed too. Non-finite or negative thresholds and an ignore-after-typing window over 10 s are refused, as is any edit after which the loader would replace the settings with the defaults.

As built, each control saves as soon as it changes; text fields save when submitted or when they lose focus, and script editors also save 1.5 s after typing stops (instead of the 300 ms debounce of earlier drafts of this spec).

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
    case click                                                 // physical press (04 §14), M7
    case doubleClick
    case longClick(repeatIntervalMs: Int?)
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
    public var launchAtLogin: Bool               // v1.0: not applied; the menu drives SMAppService (09 §12)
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

**As built (G5).** `disabledDeviceIDs` is applied: on each load the runtime hands it to the `DeviceManager`, which unregisters the frame callback of those trackpads (it never stops them, [03 §5.1](03-touch-input.md#51-never-stop-a-shared-device-101)) and registers it again when they are turned back on. `logLevel` filters what goes into `magictouch.log` (the unified log always gets every line): `debug` and `info` keep everything, `notice` leaves out `MISSED` and `STEP` lines, `error` keeps only `START`, `CONFIG` and `ISSUE` lines. `pauseShortcutName` is not used: the global on/off shortcut is stored by KeyboardShortcuts in `UserDefaults` (Settings ▸ General).

## 3. Validation

`ConfigValidator.validate(config) -> [ValidationIssue]`. Rules with errors are **kept in the file**, but the engine skips them and the UI shows them with a red badge. The checks are:
- `fingers` is between 1 and 5.
- `zoneID` exists.
- `profileID` exists. If it does not, move the rule to the "Default" profile.
- The gesture is compatible with the finger count:
  - pinch and rotate need ≥ 2 fingers
  - tipTap needs ≥ 2 fingers
- A 1-finger click, doubleClick or longClick on the Whole Pad is an error, and a 2-finger one a warning ([04 §9](04-gesture-engine.md#9-static-conflict-analysis-used-by-the-editor)). They take every normal click or secondary click.
- A continuous gesture (slide, continuous pinch or rotate) must have an `adjust`, `stepped`, `systemKey` or `none` action. Other actions are allowed but run on every step, so this is a warning.
- Each zone rect lies within [0,1] and is at least 0.05 × 0.05.
- Shortcut or app references exist. This is a warning, checked lazily.

## 4. Versioning and migration

- `schemaVersion` is an integer. `ConfigMigrator` holds an ordered list of `(from: Int, migrate: (inout JSONObject) throws -> Void)` steps that operate on a raw `[String: Any]` / `JSONValue` tree before decoding.
- On load:
  1. If `schemaVersion < current`: back up, run the migrations in order, then save.
  2. If `schemaVersion > current` (the file came from a newer app): open **read-only**, show an issue ("Config created by a newer Magic Touch"), and do not overwrite it.
  3. If the file cannot be used at all (invalid JSON, wrong top-level shape): keep the last valid config; on the first load, load the newest valid backup in memory, and show an issue. The broken file is left untouched (it is the user's file).
- **Unknown action or gesture types** decode to `.unsupported(raw: JSONValue)`. They round-trip unchanged and are shown as "Unsupported (requires newer version)".

## 5. Import and export

- **Export:** pick the rules to export, either all or a selection. The output includes the referenced zones and profiles, and IDs are kept.
- **Import:**
  1. Parse the file and run the security review sheet if it contains script or shell actions.
  2. Remap IDs that clash.
  3. Merge zones with the same name and rect.
  4. Ask "Add to existing" or "Replace all".
- Drag-and-drop of a `.magictouch` file onto the Rules list triggers import.

**As built (G5)** — `RuleTransfer` and `ImportMerge` in `RuleEditing`, with File ▸ Import Rules… (⌘O), Export Rules… (⇧⌘E) and Export Selected Rules…:
- **Export** writes `{"kind": "ruleExport", "schemaVersion": 1, "zones": […], "profiles": […], "rules": […]}`: the chosen rules (or all that load) as they are in the file, with explicit rule `"id"`s kept, and with zone and profile references rewritten to names; plus the zones they use and the profiles other than Default, each with its `"id"`. The file is valid config JSON (the loader warns about `"kind"` only).
- **Import** accepts a `.magictouch` file or a whole `config.json` (any other `"kind"` is refused) and loads it with the normal loader; rules that don't load are listed and left out.
  1. **Security review.** Every AppleScript `source` and shell `command`, at any depth (sequences, stepped actions), is listed in the import sheet; Import stays disabled until "I've read these scripts and trust them" is checked.
  2. **Zones** the imported rules use are merged with a zone of the same name and rectangle (or the same preset with the same rectangle). A zone whose name is taken by a different rectangle is added as "Name 2" (a preset copy loses `builtInPreset`), and the imported rules point at it.
  3. **Profiles** are merged by name; new ones are appended.
  4. **IDs** that clash with the file's (rule, zone or profile) get new UUIDs; files without IDs get name-derived ones. Rule names that are taken get " 2", " 3", …
  5. **Add to existing** appends the rules; **Replace all** deletes every rule first (zones and profiles stay). Either way it is one edit: backed up, validated, undoable. The imported rules are selected.
- Opening a `.magictouch` file in Finder (the app declares the `com.magictouch.rules` type, conforming to `public.json`) opens the same sheet. `magictouch://import?url=…` is not built.

## 6. Example config

This is the Starter Pack subset from [01 §4](01-product.md#4-starter-pack-default-config), together with the user's examples.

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

## 8. Implementation notes (M3)

`ConfigStore` (`ConfigLoader`, `ConfigNormalizer`, `ConfigValidator`, `ConfigMigrator`, `StarterPack`, `ConfigWriter`) implements §1–§4 like this:

- **Two levels of errors.** A file that is not JSON, whose top level is not an object, whose sections have the wrong shape (for example `"rules": {}`) or whose `schemaVersion` is newer than the build is a *file error*: the last valid config stays active. A broken rule (bad field, unknown zone, unknown gesture or action type, invalid `keys`, duplicate name, fingers outside 1–5, …) is a *rule error*: that rule is left out, every other rule loads, and `mtctl validate` exits 2. A zone or profile with an error is left out too (rules that use it then report "no zone named …").
- **Name resolution.** Zone and profile names match case-insensitively. `"zone"` also accepts a preset key or name (`"rightEdge"`, `"Right Edge"`, `"Top-Left Corner"`) and `"Whole Pad"`; a preset that is not declared is added implicitly. The `"zones"` array may list a preset key as a plain string, and a zone object named like a preset may omit `rect`. Unknown profile names fall back to "Default" with a warning.
- **Short forms.** `"gesture": "tap"` means `{"type": "tap"}` (any type without parameters), and `"action": "none"` means `{"type": "none"}`. `"keys"` also accepts `plus`/`minus` (and `cmd++`) for `=`/`-`, `enter`, `esc`, `backspace` and `forwarddelete`.
- **System commands** are a plain string (`"missionControl"`) or, when they take a parameter, an object: `{"type": "switchToSpace", "space": 2}`, `{"type": "screenshot", "kind": "interactive" | "selection" | "fullScreen"}`. Pinch directions are `"in"`/`"out"` and rotate directions `"cw"`/`"ccw"`. Missing `settings` keys take their defaults.
- **Unknown keys** in the top level, settings, rules and triggers are warnings; unknown gesture and action types are errors (they would otherwise be typos).
- **Writing.** The store writes the default config (first launch, `mtctl init`), migrations and, since G1, the edits the user saves in the rule editor (`saveEdit`, §1.2), always atomically. `ConfigWriter` writes keys in a readable order with `"$schema"` first. `mtctl` never writes, except `init`.
- **Watching.** A `DispatchSource` on the file (write, extend, attrib, link, delete, rename, revoke). After a delete or rename it re-arms on the new file (polling every 50 ms until it exists). Bursts are coalesced for 100 ms and unchanged content is ignored. Measured: an edit shows `CONFIG Reloaded` in the log about 110–190 ms after the save.
- **IDs** are UUID v5 (SHA-1) of `"rule:"`, `"zone:"` or `"profile:"` plus the name, in the namespace `4D544348-5A6B-4E2C-9F21-3B7A0D11C0DE`.
- **Gesture availability.** Rules whose gesture type had no recognizer yet (slide, pinch, rotate, tip-tap before M4) load fine; the engine skips them, the log says why, and `mtctl validate` reports a warning. Since M4 every gesture type runs; a 1-finger `tipTap` is the remaining engine-invalid trigger (it needs a resting finger).
- **Schema (§7).** `Schema/magictouch-config.schema.json` describes the hand-editable format (optional IDs, names, short forms). Tests validate the Starter Pack, `scripts/e2e-config.json` and `config.example.jsonc` against it with a small validator for the keywords it uses; `mtctl validate` runs the loader and validator, which enforce the same rules with better messages, rather than a generic schema validator.

## 9. Click gestures (M7)

The click family ([04 §5.2](04-gesture-engine.md#52-recognizer-state-machines), [04 §14](04-gesture-engine.md#14-physical-clicks-m7)) adds three gesture types:

```jsonc
{ "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "click" },
  "action": { "type": "mouseClick", "button": "middle" } },
{ "name": "Mission Control", "trigger": { "fingers": 1, "zone": "Top-Right Corner", "gesture": "doubleClick" },
  "action": { "type": "system", "command": "missionControl" } },
{ "name": "Volume Up (hold)", "trigger": { "fingers": 2, "zone": "Right Edge", "gesture": { "type": "longClick", "repeatIntervalMs": 150 } },
  "action": { "type": "systemKey", "key": "volumeUp" } }
```

- `"click"` and `"doubleClick"` take no parameters, so the short form applies. `longClick` takes an optional `repeatIntervalMs`, like `longPress`.
- `Thresholds` gains `clickMaxDuration`, `clickMaxMovement`, `doubleClickInterval` and `longClickDuration` (defaults in [04 §5.1](04-gesture-engine.md#51-default-thresholds-thresholds)). They can be overridden per rule like every other key.
- No migration: `schemaVersion` stays 1. Older builds don't know the new types and report those rules as errors ("unknown gesture type"). Every other rule still loads.
- The Starter Pack does not change. `config.example.jsonc` and `Schema/magictouch-config.schema.json` add the three types and the four threshold keys.
