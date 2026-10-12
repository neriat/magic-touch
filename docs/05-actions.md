# 05 — Actions (ActionKit)

## 1. Dispatcher

```swift
@MainActor
public final class ActionDispatcher {
    public init(poster: EventPoster, workspace: WorkspaceService, scripts: ScriptRunner,
                windows: WindowManager, system: SystemCommandService, permissions: PermissionReading)
    public func handle(_ event: GestureEvent, rule: Rule) async -> ActionResult
}
public enum ActionResult: Sendable { case ok, skipped(SkipReason), failed(String) }
public enum SkipReason: Sendable { case dryRun, secureInput, missingPermission(Permission), disabled }
```

- **Discrete gesture:** run `rule.action`.
- **Continuous gesture:**
  - `.continuousBegan` runs `action.onBegin` if it is set.
  - Each `.continuousStep(n)` runs the stepped action `|n|` times, in the direction given by the sign.
  - `.continuousEnded` runs `onEnd` if it is set.
- The dispatcher checks preconditions before running anything:
  - required permission (§4)
  - Secure Input, for key and mouse synthesis
  - dry run
- Execution order is FIFO. Long-running actions (scripts) never block the main actor or the following gestures.
- A per-rule **cooldown** (default 0 ms, configurable) prevents double-firing.

## 2. Action catalog

The JSON `type` values are listed with each action. The schema is in [06](06-data-model.md).

### 2.1 Mouse — `mouseClick`
Parameters:
- `button`: `left | right | middle | back | forward`
- `count`: 1–3
- `modifiers`: an array of `cmd | opt | ctrl | shift | fn`

Implementation:
- Get the cursor location from `CGEvent(source: nil)?.location`.
- Post `CGEvent(mouseEventSource:mouseType:mouseCursorPosition:mouseButton:)` at that location:
  - **Left button:** `.leftMouseDown` / `.leftMouseUp`
  - **Right button:** `.rightMouseDown` / `.rightMouseUp`
  - **Middle button:** `.otherMouseDown` / `.otherMouseUp` with `.center` (button number 2)
  - **Back/forward:** `.otherMouseDown` / `.otherMouseUp` with button numbers **3/4**. Set `kCGMouseEventButtonNumber` explicitly.
- For multi-click, set `kCGMouseEventClickState` to 1…n on each down/up pair.
- Post to `.cghidEventTap`.
- Set the source state ID to `.hidSystemState`. Tag the events with `eventSourceUserData = MagicTouchMarker` (`0x4D54_4348`, "MTCH") so `EventSuppressor` never swallows the app's own events.

### 2.2 Keyboard shortcut — `keyShortcut`
Parameters:
- `keyCode`: a virtual key code (`UInt16`)
- `modifiers`
- `display`: a string such as "⌘⇧T", stored for the UI

Implementation:
- Post `CGEvent(keyboardEventSource:virtualKey:keyDown:)` for down and up, with `flags` set from the modifiers.
- Post explicit modifier key events (down before, up after) when the target app needs them. Expose this as the "Robust mode" toggle, which is off by default.
- If `IsSecureEventInputEnabled()` is true, skip with `secureInput`.

The recorder UI uses `KeyboardShortcuts.Recorder` (or a custom `NSEvent` local monitor) to capture the key code and modifiers.

### 2.3 Media and system keys — `systemKey`
Parameters: `key` is one of:
- `volumeUp | volumeDown | mute`
- `brightnessUp | brightnessDown`
- `keyboardBacklightUp | keyboardBacklightDown`
- `playPause | next | previous | fastForward | rewind`

Implementation: post an `NSEvent.otherEvent(with: .systemDefined, …, subtype: 8, data1: (keyCode << 16) | (down ? 0xA00 : 0xB00), data2: -1)` pair through its `cgEvent?.post(tap: .cghidEventTap)`. The NX key codes are:

| Key | NX_KEYTYPE |
|---|---|
| volumeUp | 0 |
| volumeDown | 1 |
| brightnessUp | 2 |
| brightnessDown | 3 |
| mute | 7 |
| playPause | 16 |
| next | 17 |
| previous | 18 |
| fastForward | 19 |
| rewind | 20 |
| keyboardBacklightUp | 21 |
| keyboardBacklightDown | 22 |

These events show the **native volume and brightness HUD**.
- **Fine steps:** with `fine: true`, add the `.option` and `.shift` modifier flags to the event, which gives quarter steps. This is the same as pressing ⌥⇧ with the media keys.
- **Brightness fallback:** brightness keys may not affect some external displays. In that case, log "Brightness not supported for this display". External display control over DDC is out of scope for v1.

### 2.4 Adjust (continuous convenience) — `adjust`
Parameters:
- `target`: `volume | brightness | keyboardBacklight | scrollVertical | scrollHorizontal | zoom | tabs | spaces`
- `fine: Bool`
- `invert: Bool`

Each target maps to a pair of step actions:

| Target | +1 step | −1 step |
|---|---|---|
| volume | systemKey volumeUp | volumeDown |
| brightness | brightnessUp | brightnessDown |
| keyboardBacklight | keyboardBacklightUp | keyboardBacklightDown |
| scrollVertical | `CGEvent(scrollWheelEvent2Source:units:.line, wheelCount:1, wheel1: +3)` | −3 |
| scrollHorizontal | wheel2 ±3 | |
| zoom | keyShortcut ⌘= | ⌘- |
| tabs | ⌃⇥ | ⌃⇧⇥ |
| spaces | system nextSpace | previousSpace |

There is also a generic `stepped` action: `{ "type": "stepped", "increase": <Action>, "decrease": <Action> }`.

### 2.5 System commands — `system`
Parameter: `command` is one of the values in the table below.

| command | Implementation (in order of preference) |
|---|---|
| `missionControl` | `CoreDockSendNotification("com.apple.expose.awake")` if the private symbol resolves through `dlsym` from the HIServices/Dock bridge. Otherwise `NSWorkspace.open` of `/System/Applications/Mission Control.app` |
| `appExpose` | `CoreDockSendNotification("com.apple.expose.front.awake")`. Fallback: the user's shortcut (⌃↓) |
| `showDesktop` | `CoreDockSendNotification("com.apple.showdesktop.awake")`. Fallback: F11 / `fn+F11` shortcut |
| `launchpad` / `apps` | Open `/System/Applications/Apps.app` (macOS 26). Fall back to `Launchpad.app` if it is present |
| `notificationCenter` | Simulate a click on the menu-bar clock through AX, or use `fn+N` (the macOS 26 default), whichever is available |
| `spotlight` | Post ⌘Space |
| `nextSpace` / `previousSpace` | Post ⌃→ / ⌃←. These require the "Move left/right a space" shortcuts to be enabled in System Settings, so check `com.apple.symbolichotkeys` IDs 79 and 81 and warn if they are disabled |
| `switchToSpace(n)` | ⌃1…⌃9. Uses symbolic hotkeys 118+ and the same check |
| `lockScreen` | ⌃⌘Q |
| `sleepDisplay` | `pmset displaysleepnow` via `Process` |
| `screenshot` | ⇧⌘5 / ⇧⌘4 / ⇧⌘3. The variant is a parameter |
| `dictation`, `siri` | Keyboard-shortcut fallbacks, documented as best effort |
| `forceQuitDialog` | ⌥⌘⎋ |

`SystemCommandService` encapsulates these commands. **All private Dock calls go through one file**, `DockBridge.swift`, which resolves `CoreDockSendNotification` from `/System/Library/Frameworks/ApplicationServices.framework` with `dlsym`. If the call fails, the fallback runs.

### 2.6 Open — `openApp`, `openURL`, `openFile`
- `openApp { bundleID, toggle: Bool }`
  - Launch with `NSWorkspace.shared.openApplication(at:configuration:)`.
  - With `toggle`: if the app is already frontmost, hide it.
- `openURL { url }` uses `NSWorkspace.shared.open(url)`.
- `openFile { path, withAppBundleID? }` opens files and folders. The path is stored as a bookmark-free absolute path, because the app is not sandboxed.

### 2.7 Scripts — `shortcut`, `appleScript`, `shell`
- `shortcut { name, input? }` runs `/usr/bin/shortcuts run "<name>"` through `Process`.
- `appleScript { source }`:
  - Compile once and cache an `NSAppleScript` by source hash.
  - Execute it off the main thread on a dedicated serial queue. `NSAppleScript` is not thread-safe, so all executions go through that one queue.
  - The first use targeting an app triggers the Automation permission prompt.
- `shell { command, shell: "/bin/zsh", timeout: 10s }`:
  - Run `Process` with `-lc`. Capture stdout and stderr, truncated to 4 KB, for the log.
  - Kill the process when the timeout expires.
  - The environment includes `MT_RULE_NAME`, `MT_FINGERS` and `MT_GESTURE`. Continuous steps also include `MT_STEP`.

> Scripts run with the user's privileges. The rule editor shows a clear warning badge for script actions. Imported rule files that contain script actions show a confirmation sheet that lists every script **before** import.

### 2.8 Window management — `window`
`command` is one of:
- `leftHalf | rightHalf | topHalf | bottomHalf`
- `maximize | center | restore | minimize | close`
- `fullscreenToggle | nextDisplay`

Implementation:
- Get the focused window with `AXUIElementCreateApplication(frontPID)` → `kAXFocusedWindowAttribute`.
- Set `kAXPositionAttribute` and `kAXSizeAttribute` from `NSScreen.visibleFrame`, after converting coordinates. AX uses a top-left origin on the primary screen.
- `restore` uses the last frame, stored per window in memory.

This requires Accessibility permission.

### 2.9 Sequence — `sequence`
`{ steps: [Action], delayMs: 50 }` runs the steps in order with a delay between them. Nesting depth is at most 3, and a sequence holds at most 20 steps.

### 2.10 Do nothing — `none`
`none` is useful to "block" a gesture. With claims, it suppresses the system's handling of a zone without doing anything else.

## 3. Feedback

After a gesture is handled, these optional feedbacks run, as set in Settings ▸ General (`settings.hud`, `settings.haptics`, `settings.sound`). A rule's `feedback` override (`hud`, `haptic`, `sound`) always wins over the global settings; unset fields inherit them. `FeedbackPolicy` in ActionKit makes this decision.
- **HUD:** an `NSPanel` toast at the bottom center with the rule's icon and name, plus `(dry run)` when relevant. Duration 0.8 s. See [07 §8](07-ui-ux.md#8-hud).
  - **No duplicate HUD.** Actions that make macOS show its own HUD skip the Magic Touch HUD by default: `systemKey` volume, mute, brightness and keyboard-backlight keys, `adjust` with target `volume`, `brightness` or `keyboardBacklight`, and `stepped`/`sequence` actions made only of these. Set `"feedback": {"hud": true}` on the rule to show it anyway.
- **Haptic:** `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)`. This works on Force Touch trackpads.
- **Sound:** a short system sound (`NSSound(named: "Tink")`). Off by default.
- **Continuous gestures:** haptics are rate-limited to 1 per step. When the HUD is shown for a continuous rule, it shows a step arrow, or a level bar for volume when a rule forces the HUD on.

## 4. Permission requirements per action

| Action | Accessibility | Automation | Notes |
|---|---|---|---|
| mouseClick, keyShortcut, systemKey, adjust, system (key-based), sequence with these | ✅ (to post events) | | Blocked by Secure Input (keys only) |
| window | ✅ | | |
| openApp/URL/File | | | |
| shortcut, shell | | | |
| appleScript | | ✅ for each target app | Prompted on first run |
| system via Dock bridge | | | |

## 5. Protocols (for testability)

```swift
public protocol EventPoster: Sendable {
    func post(_ events: [SyntheticEvent])        // value type describing mouse/key/system/scroll events
}
public protocol WorkspaceService { func openApp(_ id: String, toggle: Bool) async throws; func open(_ url: URL) throws; func frontmostBundleID() -> String? }
public protocol ScriptRunner: Sendable { func runShell(_ cmd: String, timeout: Duration, env: [String:String]) async -> ScriptResult; func runAppleScript(_ src: String) async -> ScriptResult; func runShortcut(_ name: String) async -> ScriptResult }
public protocol WindowManager { func perform(_ cmd: WindowCommand) throws }
public protocol SystemCommandService { func perform(_ cmd: SystemCommand) async throws }
```

`SyntheticEvent` is an enum with a `CGEvent` conversion in the live implementation. Tests assert on `[SyntheticEvent]` with a `RecordingEventPoster`.

## 6. Implementation notes (M3)

- **Results.** `ActionDispatcher.run(rule:context:)` and `run(_:context:)` return an `ActionReport`: the `ActionResult` plus `details` (how it was done, such as `posted otherMouseDown button=2 click=1` or `Dock notification com.apple.expose.awake`), script `output` (4 KB max) and the duration. The dispatcher takes an `ActionContext` (rule name, fingers, gesture, step) instead of a `GestureEvent`, so ActionKit does not depend on the engine. `SkipReason` adds `.cooldown`.
- **Protocols.** `WorkspaceService`, `WindowManager` and `SystemCommandService` are `@MainActor` and return a detail string; `PermissionReading` also reports Secure Input. Live implementations: `CGEventPoster`, `LiveWorkspace`, `LiveScriptRunner`, `AXWindowManager`, `LiveSystemCommands`, `LivePermissions`. `RecordingEventPoster` records `SyntheticEvent`s for tests.
- **Posting.** Arrow, navigation and function keys get `.maskSecondaryFn` (arrows also `.maskNumericPad`), like a real keyboard; the "Move left/right a space" hotkeys are registered with those flags. A process that exits right after posting loses system-defined (media key) events, so `mtctl` waits until 500 ms after the last post before exiting (`CGEventPoster.waitForDelivery`).
- **Adjust and stepped** already map a step to its action (§2.4; scrolling posts `scrollWheel` events of ±3 lines). A discrete trigger runs one +1 step. Continuous steps from the engine arrived with the M4 recognizers (§7).
- **System commands.** Key-based commands (`SystemCommand.postsEvents`) need Accessibility and are skipped under Secure Input; Dock-notification commands are not. `notificationCenter` posts fn+N (the AX click on the clock is not implemented). `dictation` posts the dictation key (key code 176), best effort. `siri` opens `Siri.app`. `nextSpace`/`previousSpace`/`switchToSpace` append a warning to the result when the matching symbolic hotkey is off.
- **AppleScript** runs on its serial queue in the app. Command-line tools pass `appleScriptOnMainThread: true`: without an AppKit run loop, an Apple Event a script sends to its own process (`do shell script`) gets its reply only on the main thread, otherwise it waits about 30 s. Error -1743 adds the Automation hint.
- **Shell** runs `shell -lc command` with stdin from `/dev/null`, stdout and stderr combined, SIGTERM at the timeout and SIGKILL a second later.
- **Window management** keeps the last frame of up to 50 windows for `restore`; `close` presses the close button; `fullscreenToggle` flips `AXFullScreen`; `nextDisplay` keeps the relative position.

## 7. Implementation notes (M4)

- **Continuous dispatch.** The runtime runs the rule's action once per `continuousStep(n)` with `ActionContext.step = n`; `adjust` and `stepped` repeat their step action `|n|` times in the sign's direction (`invert` flips it, `fine` adds ⌥⇧). `continuousBegan` runs nothing (the model has no `onBegin`/`onEnd` yet); `continuousEnded` writes one log line, `ENDED "Volume Strip" +6 step(s) → adjust(volume)`. Each step is a `TriggerRecord` with `kind` `step +1` (log tag `STEP`).
- **Cooldown** applies to discrete firings only; steps of a continuous gesture skip it.
- **HUD (continuous variant).** Steps show a capsule with the rule's name and, for `adjust volume`, a level bar read from CoreAudio (`SystemVolume`, the default output device's virtual main volume) 60 ms after the key event; other targets show a step arrow. Steps do not play the sound. **Haptics** for steps are rate-limited to one per 40 ms.
