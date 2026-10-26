# 09 — System Integration

## 1. Permissions

| Permission | Why | Check | Request / deep link |
|---|---|---|---|
| **Accessibility** (required for most features) | Posting synthetic mouse and keyboard events, the active (filtering) CGEventTap, and AX window management | `AXIsProcessTrusted()` | `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])` once. After that, open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` |
| **Input Monitoring** (optional) | A listen-only keyboard tap for "ignore after typing". Also a fallback if a future macOS gates MultitouchSupport | `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` | `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)`. Then `…?Privacy_ListenEvent` |
| **Automation** (per target app) | AppleScript actions | Not queryable up front. Handle error `-1743` | Prompted by the system on first use. Deep link `…?Privacy_Automation` |

`PermissionCenter` (in `SystemIntegration`, used by `MagicTouchRuntime`):
- Publishes `accessibility`, `inputMonitoring: PermissionStatus`.
- Refreshes on `NSApplication.didBecomeActiveNotification`, every 5 s while any permission is missing, and on demand (`mtctl doctor`).
- When Accessibility changes to granted, it starts the event tap without needing a relaunch, and clears the issue. On recent macOS the trust state sometimes needs a relaunch. If `CGEvent.tapCreate` returns nil while trusted, the issue becomes "Relaunch to finish enabling", with a Relaunch item in the menu.
- Missing permissions are **issues, not blockers**. The engine still runs and logs gestures. Actions that need the permission are skipped with `missingPermission`, and the log says so.

### 1.1 First launch (v1.0)
There is no wizard in v1.0; that is Phase 2. On first launch the app:
1. Writes the default config if none exists ([01 §4](01-product.md#4-starter-pack-default-config)).
2. Calls `AXIsProcessTrustedWithOptions` with the prompt option once, which shows the system Accessibility prompt.
3. Posts the notification "Magic Touch is running. Edit your gestures in config.json" ([07 §0.4](07-ui-ux.md#04-notifications)).
4. Logs a summary: config path, rule count, devices found, and permission state.

`mtctl doctor` is the self-service check for everything else.

### 1.1a First launch with onboarding (Phase 2, G5)
Since G5 the first launch opens the onboarding window ([07 §7](07-ui-ux.md#7-permissions-screen-and-onboarding)) instead of steps 2 and 3:
1. At launch, before the runtime starts, the app notes whether `config.json` exists. If it doesn't (and the onboarding was never completed), it sets `MTOnboardingPending` in `UserDefaults`.
2. The runtime writes the default config as before (step 1 above, with the built-in gestures considered).
3. While `MTOnboardingPending` is set and `MTOnboardingCompleted` is not, the `"onboarding"` window is presented at launch, and the app neither shows the system Accessibility prompt by itself nor posts the welcome notification. The wizard's Accessibility page shows the prompt (Allow Access…) and polls `AXIsProcessTrusted()` every second.
4. Finishing or closing the wizard sets `MTOnboardingCompleted`. Help ▸ Show Onboarding opens it again; Settings ▸ Advanced ▸ Reset Magic Touch… sets it pending again.
5. Users who already had a config (upgrading from 1.0) don't see it at launch. `--request-accessibility` and `magictouch://request-accessibility` still show the prompt, so `mtctl doctor --fix` and `make grant` are unchanged.

### 1.2 Stable signing for development (important)
macOS ties the Accessibility grant to the app's code signature. **Ad-hoc signed builds** (the M0 default when no team is configured) get a new signature on every build, so **the Accessibility grant is lost after every rebuild**. Gestures then silently stop posting events. Fix:
- **Preferred:** sign Debug builds with a stable identity. Use an Apple Development certificate (`MT_TEAM_ID`), or a **local self-signed code-signing certificate**: `make dev-cert` (`scripts/dev-cert.sh`) creates one named "Magic Touch Dev", and `make build` uses it automatically when it exists (order: team, then dev certificate, then ad hoc; force one with `SIGN=team|dev|adhoc`).
  - The identity lives in **its own keychain**, `~/Library/Keychains/magictouch-dev.keychain-db`, with a fixed password (`magictouch-dev`), not in the login keychain. That keeps the whole flow non-interactive: the key's partition list can be set without the user's login password, so `codesign` never shows a "wants to access key" dialog, and no admin prompt is needed. The keychain is added to the user's search list. The certificate is self-signed, trusted by nobody (`security find-identity` lists it as `CSSMERR_TP_NOT_TRUSTED`), and only signs local Debug builds; Xcode and `codesign` accept it, and TCC keys the grant to its designated requirement (`identifier "com.magictouch.app" and certificate leaf = H"…"`), which stays the same across rebuilds.
  - The script is idempotent; `scripts/dev-cert.sh --remove` deletes the keychain. `make build` unlocks the keychain before building.
  - Dev-signed Debug builds turn the hardened runtime off (`ENABLE_HARDENED_RUNTIME=NO`), as Xcode does for ad-hoc Debug builds: library validation would otherwise reject the Debug dylib and Sparkle, which carry no team ID.
- **Granting:** macOS does not let an app grant itself Accessibility, and Magic Touch never edits the TCC database or clicks in System Settings. `make grant` (or `mtctl doctor --fix`) makes it as short as possible: it builds (with the dev certificate when present), asks the terminal's own grant if missing, launches the app (or sends the running app `magictouch://request-accessibility`) so the app shows its own system prompt and appears in the list, opens System Settings ▸ Privacy & Security ▸ Accessibility (`x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`), reveals `Magic Touch.app` in Finder for dragging into the list, then polls the app's status file until the grant shows up (3-minute timeout) and prints "✔ Accessibility granted". With the dev certificate this is needed once.
- `mtctl doctor` warns when the running app is ad-hoc signed: "Accessibility will reset on every rebuild — run `make dev-cert`."
- To start clean: `tccutil reset Accessibility com.magictouch.app`.
- Document all of this in CONTRIBUTING.

## 2. Info.plist and entitlements

**Info.plist** (key items):
- `LSUIElement` = `YES`
- `LSMinimumSystemVersion` = `26.0`
- `NSAppleEventsUsageDescription` = "Magic Touch runs AppleScript actions you configure for your gestures."
- `NSHumanReadableCopyright`
- `SUFeedURL` = `https://neriat.github.io/magic-touch/appcast.xml`
- `SUPublicEDKey` = `<ed25519 public key>`
- `SUEnableAutomaticChecks` = `YES`
- `UTExportedTypeDeclarations` for `com.magictouch.rules` (`.magictouch`) and `com.magictouch.recording` (`.mtrec`)
- `CFBundleDocumentTypes` for opening those files, which triggers import or replay

**As built (G5).** Info.plist declares `com.magictouch.rules` (`.magictouch`, conforming to `public.json`) in `UTExportedTypeDeclarations`, and a `CFBundleDocumentTypes` entry (Viewer, Owner) for it: opening such a file sends it to `application(_:open:)`, which opens the import sheet ([06 §5](06-data-model.md#5-import-and-export)). `.mtrec` is not declared (recordings are an `mtctl` feature).

**Entitlements** (`MagicTouch.entitlements`). The app is **not sandboxed**.
- `com.apple.security.app-sandbox` = **false** (omit the key)
- `com.apple.security.automation.apple-events` = `true`. Hardened runtime requires it to send Apple Events.
- Use no `disable-library-validation`. Loading a system private framework through `dlopen` from `/System/Library/PrivateFrameworks` is allowed under hardened runtime, because it is platform-signed.

## 3. Event tap (`EventSuppressor`)

Purpose: suppress the system's handling of touches that a Magic Touch rule owns (see the claims in [04 §7](04-gesture-engine.md#7-claims-and-event-suppression)), and observe activity for the device watchdog.

Setup:
- `CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback:…, userInfo:…)`.
  - If the HID-level tap is unavailable, fall back to `.cgSessionEventTap`.
- **The event mask** includes:
  - `scrollWheel`
  - `leftMouseDown/Up`, `rightMouseDown/Up`, `otherMouseDown/Up`
  - the raw types **29 (gesture)**, **30 (magnify)**, **31 (swipe)**, **18 (rotate)**, **19/20 (begin/end gesture)**, **32 (smart magnify)** and **34 (pressure)**. The Swift enum lacks these types, so build the mask with `1 << rawValue`.
- The tap runs on its own thread with its own `CFRunLoop`. It is added in common modes.

Callback logic (O(1); no allocation):

```
if event.getIntegerValueField(.eventSourceUserData) == MagicTouchMarker → pass
switch type:
  case tapDisabledByTimeout, tapDisabledByUserInput:
       re-enable tap; increment counter; pass
  let claim = engine.claimState.load()
  case scrollWheel:
       if claim.suppressScroll → nil (swallow); also remember scroll sequence as suppressed
       else if event is momentum of a suppressed sequence → nil
       else pass
  case gesture/magnify/swipe/rotate/begin/end/smartMagnify:
       if claim.suppressGestures → nil else pass
  case left/right/otherMouseDown/Up:
       left/right only: record phase, button, timestamp in ButtonActivityCell   (click gestures, 04 §14)
       if claim.clickArmed && leftMouseDown/rightMouseDown → nil (pair down/up)
       else if claim.suppressClicks && withinClickWindow → nil (pair down/up) else pass
  default: pass
```

Notes:
- **Dock-level gestures** (Mission Control, Spaces swipes, Launchpad pinch, Show Desktop spread) are handled by the Dock/WindowServer, and **cannot be reliably blocked** by swallowing type-29 events. The spec treats them as **not suppressible**. Conflicts are therefore resolved by telling the user to disable the built-in gesture (§4).
- App-level gestures do get blocked inside apps: Safari back/forward swipes, pinch-zoom, rotate, and smart zoom.
- Keep the callback fast. A slow tap gets disabled by timeout and adds input latency everywhere. Use no logging inside the callback; increment atomic counters only.
- **Click gestures (M7, [04 §14](04-gesture-engine.md#14-physical-clicks-m7)).** The tap is the only source of physical presses: `MTTouch` has no button state. A click rule therefore needs the event tap, and so Accessibility. Without the tap, click rules can't fire; the app raises the issue "Click gestures need Accessibility" and `mtctl doctor` prints it on its "Click gestures" line. A secondary click (two fingers, or a corner click with `TrackpadCornerSecondaryClick`) arrives as `rightMouseDown` and counts as a press like `leftMouseDown`. `otherMouseDown` is never a trackpad press.

## 4. Coexisting with built-in gestures

`SystemGestureReader` reads the current trackpad preferences with `CFPreferencesCopyAppValue` from two domains: `com.apple.AppleMultitouchTrackpad` and `com.apple.driver.AppleBluetoothMultitouch.trackpad`. It re-reads on app activation.

| Pref key | Meaning | Conflicts with |
|---|---|---|
| `TrackpadThreeFingerTapGesture` (2 = Look up) | 3-finger tap → Look Up | 3-finger tap rules |
| `TrackpadThreeFingerDrag` | 3-finger drag | Any 3-finger slide or swipe |
| `TrackpadThreeFingerHorizSwipeGesture` (1 = pages, 2 = spaces) | 3-finger horizontal swipe | 3-finger left/right swipes |
| `TrackpadThreeFingerVertSwipeGesture` (2 = Mission Control/Exposé) | 3-finger vertical swipe | 3-finger up/down swipes |
| `TrackpadFourFingerHorizSwipeGesture` (2 = spaces) | 4-finger horizontal | 4-finger left/right |
| `TrackpadFourFingerVertSwipeGesture` (2) | 4-finger vertical | 4-finger up/down |
| `TrackpadFourFingerPinchGesture` / `TrackpadFiveFingerPinchGesture` (2) | Launchpad/Apps and Show Desktop | 4/5-finger pinch rules |
| `TrackpadTwoFingerFromRightEdgeSwipeGesture` (3) | Notification Center | 2-finger edge-swipe from the right edge |
| `TrackpadTwoFingerDoubleTapGesture` | Smart zoom | 2-finger double-tap |
| `TrackpadRightClick` / `TrackpadCornerSecondaryClick` | Secondary click | 2-finger tap rules (handled by `suppressClicks`) |
| `TrackpadPinch`, `TrackpadRotate` | Zoom and rotate in apps | Pinch and rotate rules (handled by suppression) |
| `Clicking` (tap to click) | Tap to click | 1-finger tap rules |

The output is `[SystemGesture]` with fields `id`, `title`, `enabled`, `fingers`, `gestureKind` and `suppressible: Bool`. `ConflictAnalyzer` uses this list, and so do the Settings ▸ System Gestures list and onboarding.

The fix action is "Open Trackpad Settings": `x-apple.systempreferences:com.apple.Trackpad-Settings.extension`. Magic Touch **never writes** to these preference domains. Writing them requires restarting the Dock and is fragile.

## 5. Secure Input and typing detection

- `IsSecureEventInputEnabled()` (Carbon) is checked when a key action is about to post (no polling). Its state is shown in `mtctl doctor`. Key actions are skipped with `secureInput` when it is on, and the log line says so.
- "Ignore after typing" uses a listen-only `CGEventTap` on `keyDown`, which needs Input Monitoring. Each keydown writes a timestamp to an atomic (`KeyActivityCell`). The engine reads that atomic when a session begins (§12).

## 6. Sleep/wake and device changes

| Event | Handling |
|---|---|
| `NSWorkspace.willSleepNotification` | Unregister the device callbacks (never stop a device, [03 §5.1](03-touch-input.md#51-never-stop-a-shared-device-101)), end any session, clear claims |
| `NSWorkspace.didWakeNotification` | After 1 s: re-enumerate and re-register the devices ([03 §5](03-touch-input.md#5-devicemanager-touchcore--systemintegration-glue)) and verify the event tap is enabled |
| `NSWorkspace.sessionDidResignActiveNotification` (fast user switching) | Pause the engine and the tap |
| `sessionDidBecomeActiveNotification` | Resume |
| IOKit hot-plug | Re-enumerate devices |
| Screen lock (`com.apple.screenIsLocked` distributed notification) | Pause the engine (no recognition, no actions) until `com.apple.screenIsUnlocked` |

## 7. Frontmost app

`FrontmostAppObserver` listens to `NSWorkspace.didActivateApplicationNotification`. It emits the bundle ID to the engine context and to the Profiles "Active now" indicator.

## 8. Login item

- Use `SMAppService.mainApp.register()` / `unregister()`.
- Show the actual `status` in Settings, which can be `.requiresApproval`. In that case, show "Approve in System Settings ▸ General ▸ Login Items" with a button that calls `SMAppService.openSystemSettingsLoginItems()`.
- `.notFound` from `SMAppService.mainApp` means "never registered" for an app in a normal location; treat it as off. Only a copy on a read-only volume or an App Translocation copy is genuinely unavailable.

## 9. Single instance and URL scheme

- **Single instance:** on launch, if another instance with the same bundle ID is running, activate it and quit.
- **URL scheme** `magictouch://`, used for automation and docs links:
  - `magictouch://toggle` toggles the global enable
  - `magictouch://pause?minutes=15` pauses (1–1440 minutes; 15 when `minutes` is missing)
  - `magictouch://resume` ends a pause
  - `magictouch://reload` reloads the config
  - `magictouch://request-accessibility` shows the system Accessibility prompt (`mtctl doctor --fix`)
  - Debug builds only: `magictouch://debug/simulate?…` ([13 §9](13-cli-and-verification.md#9-implementation-notes-m4))
  - Phase 2: `magictouch://rule/<uuid>` opens the editor for a rule; `magictouch://import?url=…` asks for confirmation before importing (neither is built yet; opening a `.magictouch` file imports it, §2)
- **Reopen (G5):** opening the app again while it runs (Finder, Spotlight, `open -a`) shows the main window, which is the way back when Settings ▸ "Show menu bar icon" is off. With the icon off, the main window also opens at launch.

## 10. Privacy

- The app makes no network requests except Sparkle update checks. Sparkle's system profiling is **disabled**.
- Logs never contain AppleScript or shell sources at `info` level. They are included only at `debug`.
- The diagnostics export (`mtctl doctor --export`, §12) contains config (scripts redacted unless `--include-scripts`), device info, OS version, the last 2 h of the unified log for the subsystem, and the permission states.

## 11. Implementation notes (M4)

**Event tap (§3)** — `EventSuppressor` in `SystemIntegration`.
- It creates a `.cghidEventTap` head-insert tap (falling back to `.cgSessionEventTap`) on a dedicated thread (`com.magictouch.eventtap`, user-interactive QoS) with its own run loop. The app starts it when Accessibility is granted (and again when the grant arrives); if creation fails while trusted, the issue "Event tap not running" offers Relaunch. `mtctl` and tests never run it.
- The claim comes from a closure that does one atomic load (`ClaimStateCell.loadPacked()`), OR-ed with a second cell the debug simulation uses (docs/13 §9). `SystemIntegration` does not depend on the engine: `SuppressionClaim(packed:)` reads the same bit layout as `ClaimState`, and a test pins that.
- The decision is a pure value type, `SuppressionPolicy`, table-tested: marked events pass; scroll is swallowed while the claim suppresses it; the sequence is remembered, so momentum (`momentumPhase` 1–3) and the tail (`scrollPhase` changed/ended) of a suppressed sequence are swallowed after the claim clears, until the momentum ends or a new sequence begins (`scrollPhase` began/may-begin). If an app already saw the sequence begin, its ended/cancelled event passes so the app can close it. Gesture types 29/30/31/18/19/32/34 are swallowed while claimed; the end-gesture type 20 is swallowed only when its begin was. A mouse down is swallowed while the claim suppresses clicks, and its up only if the down was, so no button stays stuck.
- **Leak counter:** scroll events with a phase (trackpad scrolls) that passed in a sequence that a claim then started swallowing; added once per sequence when the swallowing starts. Counters (scroll, momentum, gestures, clicks, leaked, re-enabled) are atomics; the status file and `mtctl doctor` show them.
- `tapDisabledByTimeout`/`ByUserInput` re-enable the tap and count it.

**Built-in gestures (§4)**
- `SystemGestureReader` reads the whole table above, plus `TrackpadFiveFingerPinchGesture` and `TrackpadCornerSecondaryClick`. A key missing from both domains means the user never changed it, so the macOS default applies (four-finger swipes, pinches, Notification Center, smart zoom, pinch, rotate and secondary click on; three-finger gestures, three-finger drag, corner click and tap to click off). `SystemGesture` (now in `ConfigModel`, with `kind` and `settingsPath`) marks as **suppressible** only the app-level ones Magic Touch really swallows: two-finger pinch and rotate, secondary click and tap to click. Look up, smart zoom, three-finger drag and every Dock gesture are not.
- The settings are read when the config loads or reloads (and by every `mtctl validate`/`doctor`), not on app activation: an `LSUIElement` app rarely becomes active. Reload the config (menu or `magictouch://reload`) after changing them.
- **Starter Pack (first launch, `mtctl init`):** a rule that would duplicate an enabled built-in gesture Magic Touch can't suppress is written disabled, and the log (or `init`) says which and why (`StarterPack.build(system:)`). With the default settings nothing is turned off; with Look up on a three-finger tap, Middle Click is.

## 12. Implementation notes (M5)

**Frontmost app and profiles (§7)** — `FrontmostAppObserver` feeds the engine context on every activation. `CompiledRuleSet.profileActivity(frontmost:)` resolves the active profiles the same way the engine does (docs/04 §13); the runtime logs `STATE  Profiles for <bundle ID>: …` when the set changes (not on every app switch), and the status file has `frontmost` and `profiles` (`{active, disabledBy}`).

**Secure Input and typing (§5)**
- Secure Input is checked when a key action posts; the action is skipped with `secureInput` (the log's `FIRED` line says "Secure Input is on"). Clicks and media keys still run.
- `KeyActivityMonitor` (`SystemIntegration`) is a listen-only `.cgSessionEventTap` on `keyDown` on its own thread; the callback ignores Magic Touch's own events (marker) and does one atomic store of `CLOCK_UPTIME_RAW` seconds. It runs only while `settings.ignoreAfterTypingMs > 0` (it starts and stops with config reloads). If it can't be created, the issue "Ignore-after-typing is on, but the keyboard tap can't start" points to System Settings ▸ Privacy & Security ▸ Input Monitoring. `mtctl` never runs it.
- `GestureEngine(keyActivity:)` reads the cell at each frame and converts it to the frame timebase with the same offset the ticks use; a session that begins less than `ignoreAfterTypingMs` after the last key press is ignored (`ignoredAfterTyping`).

**Sleep, wake, user switching, screen lock (§6)** — `DeviceEventMonitor` reports all of them (plus hot-plug); `MagicTouchRuntime.handleSystemEvent(_:)` handles them and writes one `STATE` line each.
- Sleep, fast user switching and screen lock are **suspensions**: the engine context is paused and `GestureEngine.reset()` drops the session in progress, pending double-taps and deferred taps without firing, and clears the claim. Fast user switching also stops the event tap (restarted on return). The status file lists them in `suspended`.
- Wake: the device manager re-registers the devices after 1 s (unregister + register; since 1.0.1 it never stops or restarts them, [03 §5.1](03-touch-input.md#51-never-stop-a-shared-device-101)); screen unlock and switching back to the user re-register them the same way; 1.5 s after wake the runtime checks the event tap (`CGEvent.tapIsEnabled`, re-enabling it if needed) and logs `STATE  After wake: Built-in Trackpad running; event tap running (hid level)`.
- Hot-plug: `STATE  Trackpad connected or disconnected; re-enumerating devices`, then `STATE  Devices: …` when the list changes.
- Screen lock pauses recognition as well as actions (the Playground that needed recognition while locked is gone).
- Watchdog ([03 §5](03-touch-input.md#5-devicemanager-touchcore--systemintegration-glue)): the event tap stamps "trackpad activity" (an unmarked scroll with a scroll phase, or a gesture-family event; mouse wheels and momentum don't count) in an atomic. The runtime's 1-second status loop passes fresh activity (newer than the last check, at most 2 s old) to `DeviceManager.noteTrackpadActivity()`, which re-registers devices that have all been silent for 10 s; each re-registration is a `STATE  Watchdog: …` line and counts in the status file (`watchdog.restarts`).

**Tap to click (§4)** — the runtime reads `Clicking` from the built-in gestures when the config loads and passes it as `EngineContext.tapToClick`. With tap to click off, taps make no click, so tap and tip-tap claims don't suppress clicks (tip-taps still suppress scrolling and gestures). The status file and `mtctl doctor` show it.

**Login item (§8)** — the menu's Launch at Login reflects `SMAppService.mainApp.status`: approved or waiting for approval shows checked; while it waits, the menu adds "Approve Launch at Login in System Settings…" (and toggling it on opens System Settings ▸ General ▸ Login Items), and the app re-reads the state every 3 s until it changes. The status file (`loginItem`: `enabled`, `requiresApproval`, `notRegistered`, `notFound`) and `mtctl doctor` show it. **M6 fix:** `SMAppService.mainApp.status` is `.notFound` for an app that was simply never registered (Background Task Management has no record of it), so `LoginItem.resolve(_:bundleURL:)` maps `.notFound` to `notRegistered` ("off") and keeps `notFound` ("unavailable") only for a bundle on a read-only volume (the mounted DMG) or an App Translocation copy, which macOS can't register. The status is read inside the app (the status file), never by `mtctl` itself, because `SMAppService.mainApp` describes the calling process. Doctor marks `enabled` ✔, `notRegistered` ℹ, `requiresApproval` and `notFound` ⚠, each with its own hint. `settings.launchAtLogin` in the config is **not applied** in v1.0: the app never changes the login item on its own, only from the menu (deviation from 06 §2, where it was "mirrored"; a hand-edited config should not register login items).

**Single instance and URL scheme (§9)** — at launch the app looks for another running app with its bundle ID (another copy, such as an installed release next to a Debug build), activates it and exits. `URLCommand` parses the URLs (pure, unit-tested); the runtime performs toggle, pause, resume and reload, and logs ignored URLs. `mtctl simulate --via-app` sends its debug URL to the running copy (`open -a <bundlePath from the status file>`), so an installed copy that Launch Services prefers is never launched by mistake; `scripts/e2e.sh` does the same with `open -g -a`.

**Diagnostics (§10)** — `mtctl doctor --export <path.zip|folder> [--include-scripts] [--log-hours 2]` writes a zip (`ditto`, no resource forks) with `doctor.txt`/`doctor.json` (permissions, devices, app state), `system.txt` (macOS, model, versions), `config.json` (every AppleScript `source` and shell `command`, at any depth, replaced by `<redacted: N characters>`), `status.json` (script output redacted), `magictouch.log` and `unified.log`. The unified log comes from `/usr/bin/log show --last 2h --predicate 'subsystem == "com.magictouch.app"'` rather than `OSLogStore`, because `OSLogStore.local()` needs privileges `mtctl` doesn't have (deviation).
