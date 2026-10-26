# 02 — Architecture

## 1. High-level picture

```
 ┌────────────────────────────── MagicTouch.app ──────────────────────────────┐
 │                                                                             │
 │  MultitouchSupport (private)      CoreGraphics HID event stream             │
 │          │ C callback (MT thread)          │ CGEventTap (tap thread)         │
 │          ▼                                 ▼                                │
 │   ┌─────────────┐  TouchFrame     ┌──────────────────┐                      │
 │   │  MTSBridge  │───────────────▶ │  TouchCore        │                      │
 │   │  (C shim)   │                 │  DeviceManager    │                      │
 │   └─────────────┘                 │  FrameRingBuffer  │                      │
 │                                   └────────┬─────────┘                      │
 │                          AsyncStream<TouchFrame>                            │
 │                                            ▼                                │
 │                       ┌─────────────────────────────────┐                   │
 │                       │  GestureEngine (actor)           │                   │
 │   RuleSet snapshot ──▶│  SessionTracker → Recognizers →  │──▶ ClaimState ───┼─▶ EventSuppressor
 │   (ConfigStore)       │  Arbiter → GestureEvent          │    (atomic)      │    (CGEventTap)
 │                       └──────────────┬──────────────────┘                   │
 │                                      │ AsyncStream<EngineOutput>            │
 │                     ┌────────────────┼──────────────────┐                   │
 │                     ▼                ▼                  ▼                   │
 │            ActionDispatcher    ActivityLog         HUDController             │
 │             (ActionKit)       (os.Logger + file,   (NSPanel, optional)       │
 │                     │          recent triggers)                             │
 │                     ▼                                                       │
 │      CGEvent post / NSWorkspace / AX / Process / NSAppleScript              │
 └─────────────────────────────────────────────────────────────────────────────┘
```

Physical clicks (M7) flow the other way too: the event tap writes each unmarked left/right mouse down and up into `ButtonActivityCell` (in `TouchCore`, next to `KeyActivityCell`), and the engine reads it as `ButtonEvent`s. `MTTouch` carries no button state, so this is the only source of presses ([04 §14](04-gesture-engine.md#14-physical-clicks-m7)). The engine never sees a `CGEvent`; it stays AppKit-free and deterministic.

Everything inside the box except the menu bar and the HUD lives in **`MagicTouchRuntime`**, a UI-free library target. The app and the `mtctl` CLI both run the same runtime. The only difference is the frame source: the app always uses the real trackpad, while `mtctl` can also feed simulated or recorded frames.

## 2. Modules

All library code lives in one local Swift package, **`MagicTouchKit`**, with these targets. The app target is a thin layer of UI and composition.

| Target | Kind | Depends on | Responsibility | Spec |
|---|---|---|---|---|
| `CMultitouch` | C target | – | Header that declares the MultitouchSupport types and function-pointer typedefs. No linking. | [03](03-touch-input.md) |
| `MTSBridge` | Swift | `CMultitouch`, `TouchCore` | Loads the framework at runtime with `dlopen`/`dlsym`, wraps devices, and forwards frames. **Only this target touches private API.** | [03](03-touch-input.md) |
| `TouchCore` | Swift | – | Value types (`TouchPoint`, `TouchFrame`, `DeviceInfo`), the `TouchSource` protocol, `DeviceManager`, `FrameRingBuffer` and the recording format. | [03](03-touch-input.md), [13 §10](13-cli-and-verification.md#10-recording-format-mtrec) |
| `GestureEngine` | Swift | `TouchCore`, `ConfigModel` | Sessions, recognizers, arbiter and claim state. Pure logic with **no AppKit**. Fully deterministic given frames and a clock. | [04](04-gesture-engine.md) |
| `ConfigModel` | Swift | – | Codable model types: `Rule`, `Trigger`, `Zone`, `Action`, `Profile` and `Settings`. | [06](06-data-model.md) |
| `ConfigStore` | Swift | `ConfigModel` | Loading, saving, migrations, file watching, import and export. | [06](06-data-model.md) |
| `ActionKit` | Swift | `ConfigModel` | Executes actions through the `EventPoster`, `Workspace`, `ScriptRunner` and `WindowManager` protocols. | [05](05-actions.md) |
| `SystemIntegration` | Swift | `TouchCore`, `ConfigModel` | Permissions, `EventSuppressor` (the CGEventTap), reading system trackpad preferences, `FrontmostAppObserver`, secure-input detection, the login item, and `DeviceEventMonitor` (IOKit hot-plug and sleep/wake notifications for `DeviceManager`). | [09](09-system-integration.md) |
| `MagicTouchRuntime` | Swift | `MTSBridge`, `TouchCore`, `GestureEngine`, `ConfigModel`, `ConfigStore`, `ActionKit`, `SystemIntegration` | **The working product without UI.** It composes config loading and watching, devices, engine, dispatcher, event suppressor, permissions, frontmost-app observer and the activity log. It accepts any `TouchSource`: live, simulated or replayed. | this doc, §3 |
| `TouchScript` | Swift | `TouchCore`, `GestureEngine`, `ConfigModel` | The gesture-description DSL that generates synthetic frames ([11 §2](11-testing-quality.md#2-touchscript-dsl)), plus `GesturePhrase`, the `mtctl simulate` phrase parser. It uses `DeviceTraits` from the engine and the direction and edge types from the config model. It is a library, not test-only, because `mtctl simulate` uses it. | [11](11-testing-quality.md), [13](13-cli-and-verification.md) |
| `RuleEditing` | Swift (Phase 2, G1) | `ConfigModel`, `ConfigStore`, `MagicTouchRuntime`, `TouchScript` | The rule editor's logic without UI: `ConfigDocument` (edits `config.json` in place, splicing only what changed), `RuleWriter` (the hand-editable form), `RuleEditorModel` (validated edits saved through `ConfigStore`, undo), rule summaries, conflict items and `RuleTester` ("Test this rule"); since G2 zone geometry and zone edits, since G5 profile and settings edits (`ProfileEdits`, `SettingsEdits`, `SettingsCatalog`), import and export (`RuleTransfer`), the onboarding flow and the cheat sheet. No AppKit, no SwiftUI. | [06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1), [07 §3](07-ui-ux.md#3-main-window) |
| **App target `MagicTouch`** | App | `MagicTouchKit`, Sparkle, KeyboardShortcuts | `@main` app. `AppCoordinator` is a thin wrapper around `MagicTouchRuntime` that adds the menu bar and the HUD. Since G1 it also has the rule editor window (`App/Editor/`, SwiftUI views over `RuleEditing`); since G5 the Settings panes (`App/Settings/`), the onboarding window (`App/Onboarding/`) and the cheat sheet (`App/CheatSheet/`). Settings ▸ Export Diagnostics… uses `AppDiagnostics` from `MTCtlCore`. | [07 §0](07-ui-ux.md#0-v10-user-interface-menu-bar-and-hud), [07 §3](07-ui-ux.md#3-main-window) |
| `MTCtlCore` | Swift | `MagicTouchRuntime`, `TouchScript`, `MTSBridge` and the models | mtctl's commands and argument parsing, as a library so tests can reach them. |
| `EngineTestSupport` | Swift (test support) | `GestureEngine`, `TouchScript` | `EngineHarness`. Not in the product. |
| `mtctl` | CLI tool (package executable) | `MTCtlCore` | Validate config, simulate gestures, replay recordings, run actions, listen live, diagnose, watch posted events, and dump raw frames. Replaces the M1 `mtdump` tool (`mtctl dump`). | [13](13-cli-and-verification.md) |

**Dependency rules:**
- No package target may import SwiftUI. Only `SystemIntegration`, `ActionKit` and `MTCtlCore` (for `mtctl doctor`, `probe` and the Accessibility grant) may import AppKit and ApplicationServices. SwiftUI lives only in the app target.
- `GestureEngine` must not import `MTSBridge`. It sees only `TouchFrame` values.
- Third-party dependencies are allowed only in the app target (Sparkle in v1.0; KeyboardShortcuts in Phase 2).
- `MagicTouchRuntime` must not import SwiftUI. It may import AppKit only where an underlying API requires it (for example `NSWorkspace` notifications).
- All side effects go through protocols, so tests can substitute fakes.

## 3. Composition root: `MagicTouchRuntime`

`MagicTouchRuntime` is `@MainActor`. It is created once by the app, or once per `mtctl` command, and owns these components:

```swift
@MainActor
public final class MagicTouchRuntime {
    public struct Options {
        public var configURL: URL            // default: ~/Library/Application Support/MagicTouch/config.json
        public var source: FrameSourceKind   // .live, .simulated(TouchScript), .replay(URL, speed)
        public var execute: Bool             // false = dry run (actions logged, not run)
        public var enableSuppression: Bool   // event tap; true for the app, opt-in for mtctl
        public var logToFile: Bool           // true for the app, false for mtctl (prints to stdout instead)
    }

    public let config: ConfigStore              // source of truth for rules/zones/settings
    public let devices: DeviceManager?          // only for .live
    public let engine: GestureEngine            // actor
    public let dispatcher: ActionDispatcher     // ActionKit facade
    public let suppressor: EventSuppressor?     // CGEventTap
    public let permissions: PermissionCenter
    public let frontmost: FrontmostAppObserver
    public let activity: ActivityLog            // log file + os.Logger + recent triggers + issues

    public var isEnabled: Bool                  // global on/off (persisted for the app)
    public var pausedUntil: Date?
    public var outputs: AsyncStream<RuntimeEvent> { get }   // gesture fired, action result, issue — for menu bar, HUD and mtctl printing

    public init(options: Options)
    public func start() async throws
    public func stop()
}
```

Startup sequence (`start()`):
1. `config.load()`. Migrate the config if needed. If no file exists, write the default Starter Pack config ([01 §4](01-product.md#4-starter-pack-default-config)) and log "Created default config at …".
2. `permissions.refresh()`. Missing permissions become issues in `activity`, with a fix hint. They are never fatal.
3. Start the frame source. For `.live`, `devices.start()` loads MultitouchSupport, enumerates devices, registers callbacks and starts hot-plug notifications.
4. `engine.start(frames:)`, with the compiled rule set from the config and the context from `frontmost`. Config changes recompile and push a new rule set without a restart.
5. Start a consumer task: `for await output in engine.outputs` → `dispatcher` (when `execute`) and `activity`.
6. Start `suppressor` if enabled and Accessibility is granted. It reads `engine.claimState`, which is atomic.
7. Register for sleep/wake notifications. See [09](09-system-integration.md#6-sleepwake-and-device-changes).

**The app** creates `MagicTouchRuntime(options: .init(source: .live, execute: true, enableSuppression: true, logToFile: true))`. `AppCoordinator` adds only the menu bar ([07 §0](07-ui-ux.md#0-v10-user-interface-menu-bar-and-hud)), the HUD and Sparkle, all driven by `runtime.outputs`.

**`mtctl`** creates a runtime with the source and flags from its arguments. See [13](13-cli-and-verification.md).

## 4. Threading and concurrency model

The design uses Swift 6 strict concurrency. Threads and executors are assigned like this:

| Context | What runs there | Rules |
|---|---|---|
| **MT callback thread** (owned by MultitouchSupport) | `MTSBridge` C callback | Copy touches into a fixed-size `TouchFrame` and push to `FrameRingBuffer`. **No allocation beyond the frame, no locks held for long, no Swift concurrency hops.** Must take well under 1 ms. |
| **Engine executor** (a dedicated `DispatchSerialQueue`, QoS `.userInteractive`) | `GestureEngine` actor, which uses a custom executor via `unownedExecutor` | Consumes frames from the `AsyncStream`, then updates sessions, recognizers and the arbiter. It publishes `ClaimState` to an `Atomic<UInt64>` (Synchronization framework) and emits outputs. |
| **Event tap thread** (a dedicated `Thread` with its own CFRunLoop) | `EventSuppressor` CGEventTap callback | Reads `ClaimState` atomically, then returns `nil` (swallow) or the event. **O(1); never touches actors.** |
| **Main actor** | UI, `AppCoordinator`, HUD, and actions that need the main thread (AX, NSWorkspace) | UI snapshots are throttled to the display refresh rate. |
| **Background tasks** (`Task.detached`, utility QoS) | Shell scripts, AppleScript compilation, `shortcuts run` | Timeouts are enforced. Results are logged. |

Frame transport:
- `FrameRingBuffer` is lock-protected with a `Mutex` from Synchronization and holds 256 frames per device.
- The MT callback appends a frame and then yields to an `AsyncStream.Continuation` created with the `.bufferingNewest(256)` policy.
- If the engine falls behind, the oldest frames are dropped and a counter increments. The counter is kept in the frame stats for diagnostics.

Engine snapshots:
- The engine emits `EngineOutput.snapshot(EngineSnapshot)` at most once per frame.
- `mtctl` (its session printer) and the engine tests use them. The app's runtime skips them.
- Any future visualizer must keep only the **latest** snapshot in a non-observed property and avoid `@Observable` mutations at 120 Hz.

## 5. Core data flow types

```swift
// TouchCore
public struct TouchPoint: Sendable, Hashable, Codable {
    public var id: Int32            // stable per contact
    public var phase: TouchPhase    // began, moved, stationary, ended, hovering
    public var position: SIMD2<Float>   // normalized 0…1, origin bottom-left (see 03 §4)
    public var velocity: SIMD2<Float>   // normalized units / second
    public var size: Float          // contact size (arbitrary units, ~0…2)
    public var angle: Float         // radians
    public var majorAxis: Float
    public var minorAxis: Float
    public var positionMM: SIMD2<Float> // absolute millimetres if available
}
public struct TouchFrame: Sendable, Codable {
    public var deviceID: UInt64
    public var timestamp: TimeInterval   // seconds, monotonic (from MT)
    public var frameNumber: Int32
    public var touches: [TouchPoint]     // ≤ 11 on hardware; capacity reserved
}
public struct ButtonEvent: Sendable, Codable {   // M7: a physical press or release (04 §14)
    public var timestamp: TimeInterval   // frame timebase
    public var phase: Phase              // .down, .up
    public var button: Button            // .primary, .secondary
}

// GestureEngine
public enum EngineOutput: Sendable {
    case gesture(GestureEvent)           // a rule fired (discrete) or stepped (continuous)
    case snapshot(EngineSnapshot)        // for mtctl and tests
    case diagnostic(EngineDiagnostic)    // rejected candidates, reasons, dropped frames
}
public struct GestureEvent: Sendable {
    public var ruleID: Rule.ID
    public var kind: Kind                // .discrete, .continuousBegan, .continuousStep(Int), .continuousEnded
    public var sessionID: UUID
    public var timestamp: TimeInterval
    public var dryRun: Bool
}
```

## 6. Error handling and logging

- Use one `Logger` per target. The categories are `bridge`, `devices`, `engine`, `actions`, `config`, `tap`, `ui` and `permissions`.
- **Activity log file.** `ActivityLog` also writes a human-readable line per event to `~/Library/Logs/MagicTouch/magictouch.log`. It rotates at 5 MB and keeps 3 files. One line per event, for example:
  ```
  2026-10-12 10:02:13.412  FIRED   "Middle Click" (3·tap, Whole Pad) → mouseClick(middle) ok 2.1ms
  2026-10-12 10:02:15.020  MISSED  "Middle Click": moved 6.1% (max 3.0%)
  2026-10-12 10:02:20.731  STEP    "Volume Strip" +1 → systemKey(volumeUp) ok
  2026-10-12 10:03:01.002  ISSUE   Accessibility not granted — actions that post events are skipped. Fix: System Settings ▸ Privacy & Security ▸ Accessibility
  2026-10-12 10:03:05.118  CONFIG  Reloaded config.json: 12 rules (1 invalid: "Launch Foo" — app com.foo.Bar not found)
  ```
  `MISSED` lines are written for rules that were candidates and failed. Use the debug log level to also log rules that were filtered out before becoming candidates.
- Errors that the user can act on go into `activity.issues`, an `[Issue]` list with a severity, message and fix hint. In v1.0 they appear in the menu bar (a ⚠︎ badge and an Issues submenu), in the log file, and in `mtctl doctor`.
  - Examples: "Accessibility not granted", "Touch input unavailable on this macOS version", "Config file invalid — loaded backup".
- Action failures (script exit code ≠ 0, app not found) are logged. The HUD shows a red variant only if the user enabled `hud.showErrors`.
- The app never crashes on bad config. Invalid rules are skipped, logged, and reported by `mtctl validate`.

## 7. State ownership summary

| State | Owner | Persistence |
|---|---|---|
| Rules, zones, profiles, settings | `ConfigStore` | `config.json` |
| Enabled/paused | `MagicTouchRuntime` | `UserDefaults` (app only) |
| Phase 2 window UI state | Views via `@SceneStorage` / `@AppStorage` | `UserDefaults` |
| Recordings | `MTRecWriter` / `MTRecReader` (in `TouchCore`), used by `mtctl dump --record` and `mtctl replay` | The `.mtrec` path given on the command line |
| Recent triggers (last 50) | `ActivityLog` | Memory only |
| Last press and release (M7) | `ButtonActivityCell`, written by the event tap, read by the engine | Memory only |
| Logs | `os.Logger` and `ActivityLog` | Unified log, plus `~/Library/Logs/MagicTouch/magictouch.log` |

## 8. Implementation notes (M3)

- **Runtime API.** `MagicTouchRuntime(options:services:)`. `Options.source` is `.live` (DeviceManager + MultitouchSupport), `.touchSource(any TouchSource)` (the UI tests' fake) or `.manual` (frames passed to `play(_:drain:speed:)`, with a `ManualClock` and ticks every 16 ms, for `simulate` and `replay`). `Services` bundles the ActionKit side-effect protocols, so tests inject fakes. `Options.app(version:stateStore:)` is the app's set-up: live input, actions, log and status files, config watching, permission issues. `mtctl` uses the same class with `execute`, `emitsEngineOutputs` and no files.
- **Events.** Instead of an `AsyncStream`, the runtime calls `onEvent` on the main actor with `RuntimeEvent` (`.triggered(TriggerRecord)`, `.engine(EngineOutput)` for mtctl, `.configLoaded`, `.stateChanged`); its state (`isEnabled`, `pausedUntil`, `menuDryRun`, `issues`, `recentTriggers`, `ruleSet`) is `@Observable` for the menu.
- **Actions run in order;** script actions (`shell`, `appleScript`, `shortcut`, sequences containing them) run in their own task so they never block the next gesture. `play` and `waitForPendingActions()` wait for them.
- **Dry run** comes from three places: the menu (persisted in `UserDefaults`), the config's `settings.globalDryRun`, and `mtctl` without `--execute`. Enabled, paused-until and the menu's dry run persist in `UserDefaults` (`MTEnabled`, `MTPausedUntil`, `MTDryRun`).
- **Log lines** use the tags `FIRED`, `STEP`, `MISSED`, `ISSUE`, `CONFIG`, plus `START` (one summary line at start: config, rule count, devices, Accessibility) and `STATE` (enable, pause, dry run, permission changes). `MISSED` is not written for `lostToHigherPriority`.
- The event tap (`EventSuppressor`) arrived in M4 (docs/09 §11): `Options.suppressesEvents` (the app only) runs it; the status file reports its state and counters.
- **M4 placement.** `ConflictAnalyzer` lives in `ConfigStore` and `SystemGesture` in `ConfigModel`, so the analysis is pure and table-tested; `SystemGestureReader` (preferences), `EventSuppressor`, `SuppressionPolicy` and `SystemVolume` (CoreAudio, for the HUD) are in `SystemIntegration`. `GestureEngine.init` takes an optional `claimState` cell, used by the debug simulation (docs/13 §9).
