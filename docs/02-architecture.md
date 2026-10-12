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
 │            ActionDispatcher   PlaygroundModel      HUDController             │
 │             (ActionKit)        (UI snapshots)      (NSPanel)                 │
 │                     │                                                       │
 │                     ▼                                                       │
 │      CGEvent post / NSWorkspace / AX / Process / NSAppleScript              │
 └─────────────────────────────────────────────────────────────────────────────┘
```

## 2. Modules

All library code lives in one local Swift package, **`MagicTouchKit`**, with these targets. The app target is a thin layer of UI and composition.

| Target | Kind | Depends on | Responsibility | Spec |
|---|---|---|---|---|
| `CMultitouch` | C target | – | Header that declares the MultitouchSupport types and function-pointer typedefs. No linking. | [03](03-touch-input.md) |
| `MTSBridge` | Swift | `CMultitouch`, `TouchCore` | Loads the framework at runtime with `dlopen`/`dlsym`, wraps devices, and forwards frames. **Only this target touches private API.** | [03](03-touch-input.md) |
| `TouchCore` | Swift | – | Value types (`TouchPoint`, `TouchFrame`, `DeviceInfo`), the `TouchSource` protocol, `DeviceManager`, `FrameRingBuffer` and the recording format. | [03](03-touch-input.md), [08](08-playground.md) |
| `GestureEngine` | Swift | `TouchCore`, `ConfigModel` | Sessions, recognizers, arbiter and claim state. Pure logic with **no AppKit**. Fully deterministic given frames and a clock. | [04](04-gesture-engine.md) |
| `ConfigModel` | Swift | – | Codable model types: `Rule`, `Trigger`, `Zone`, `Action`, `Profile` and `Settings`. | [06](06-data-model.md) |
| `ConfigStore` | Swift | `ConfigModel` | Loading, saving, migrations, file watching, import and export. | [06](06-data-model.md) |
| `ActionKit` | Swift | `ConfigModel` | Executes actions through the `EventPoster`, `Workspace`, `ScriptRunner` and `WindowManager` protocols. | [05](05-actions.md) |
| `SystemIntegration` | Swift | `TouchCore`, `ConfigModel` | Permissions, `EventSuppressor` (the CGEventTap), reading system trackpad preferences, `FrontmostAppObserver`, secure-input detection, the login item, and `DeviceEventMonitor` (IOKit hot-plug and sleep/wake notifications for `DeviceManager`). | [09](09-system-integration.md) |
| `MagicTouchUI` | Swift | all above | Reusable SwiftUI views: `TrackpadCanvas`, `ZoneEditor`, `GesturePreview`, `ActionPicker` and the Playground panels. | [07](07-ui-ux.md), [08](08-playground.md) |
| **App target `MagicTouch`** | App | `MagicTouchKit`, Sparkle, KeyboardShortcuts | `@main` app, `AppCoordinator` composition root, menu bar, windows, onboarding and HUD. | [07](07-ui-ux.md) |
| `mtdump` | CLI tool (package executable) | `MTSBridge`, `TouchCore` | Prints raw frames and records `.mtrec` files from the terminal. A debugging aid for M1. | [03](03-touch-input.md) |

**Dependency rules:**
- No target below `MagicTouchUI` may import SwiftUI or AppKit. The exception is `SystemIntegration` and `ActionKit`, which may import AppKit and ApplicationServices.
- `GestureEngine` must not import `MTSBridge`. It sees only `TouchFrame` values.
- Third-party dependencies are allowed only in the app target. KeyboardShortcuts may also be used in `MagicTouchUI` if needed for the recorder.
- All side effects go through protocols, so tests can substitute fakes.

## 3. Composition root

`AppCoordinator` is `@MainActor` and `@Observable`. It is created once in the `App` initializer and owns these components:

```swift
@MainActor @Observable
final class AppCoordinator {
    let config: ConfigStore              // source of truth for rules/zones/settings
    let devices: DeviceManager           // wraps MTSBridge
    let engine: GestureEngine            // actor
    let dispatcher: ActionDispatcher     // ActionKit facade
    let suppressor: EventSuppressor      // CGEventTap
    let permissions: PermissionCenter
    let frontmost: FrontmostAppObserver
    let playground: PlaygroundModel      // UI-facing live state
    let hud: HUDController
    let updater: SPUStandardUpdaterController // Sparkle

    var isEnabled: Bool                  // global on/off (persisted)
    var pausedUntil: Date?

    func start() async                   // wire streams, start devices, start tap
    func stop()
}
```

Startup sequence (`start()`):
1. `config.load()`. Migrate the config if needed. If no file exists, create the default config and set `firstRun = true`.
2. `permissions.refresh()`. If this is the first run or a required permission is missing, show onboarding.
3. `devices.start()`, which loads MultitouchSupport, enumerates devices, registers callbacks and starts IOKit hot-plug notifications.
4. `engine.start(frames: devices.frames, rules: config.ruleSetStream, context: frontmost.stream)`.
5. Start a consumer task: `for await output in engine.outputs` → dispatcher, playground and HUD.
6. Start `suppressor` if Accessibility is granted. It reads `engine.claimState`, which is atomic.
7. Register for sleep/wake notifications. See [09](09-system-integration.md#6-sleepwake-and-device-changes).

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
- If the engine falls behind, the oldest frames are dropped and a counter increments. The Playground shows this counter.

UI snapshot transport:
- The engine emits `EngineOutput.snapshot(EngineSnapshot)` at most once per frame.
- `PlaygroundModel` stores only the **latest** snapshot in a non-observed property.
- `TimelineView(.animation)` with `Canvas` reads that property each display frame.
- Avoid `@Observable` mutations at 120 Hz on large structs. Only coarse state (log entries, recognizer chips) is observable, and it is batched at 30 Hz.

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

// GestureEngine
public enum EngineOutput: Sendable {
    case gesture(GestureEvent)           // a rule fired (discrete) or stepped (continuous)
    case snapshot(EngineSnapshot)        // for Playground/visualizers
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
- Errors that the user can act on go into `AppCoordinator.issues`, an `[Issue]` list with a severity, message and fix action. The UI shows them in two places: as a banner in the main window and as a ⚠︎ badge on the menu bar icon.
  - Examples: "Accessibility not granted", "Touch input unavailable on this macOS version", "Config file invalid — loaded backup".
- Action failures (script exit code ≠ 0, app not found) are logged and appear in the Playground log. The HUD shows a red variant only if the user enabled "Show errors in HUD".
- The app never crashes on bad config. Invalid rules are skipped and marked invalid in the UI.

## 7. State ownership summary

| State | Owner | Persistence |
|---|---|---|
| Rules, zones, profiles, settings | `ConfigStore` | `config.json` |
| Enabled/paused | `AppCoordinator` | `UserDefaults` |
| Window and sidebar selection, Playground toggles | Views via `@SceneStorage` / `@AppStorage` | `UserDefaults` |
| Recordings | `RecordingStore` (in `TouchCore`) | `Recordings/*.mtrec` |
| Recent triggers (last 50) | `AppCoordinator` | Memory only |
| Logs | `os.Logger` | Unified log. Exported with diagnostics |
