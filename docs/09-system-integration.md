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
       if claim.suppressClicks && withinClickWindow → nil (pair down/up) else pass
  default: pass
```

Notes:
- **Dock-level gestures** (Mission Control, Spaces swipes, Launchpad pinch, Show Desktop spread) are handled by the Dock/WindowServer, and **cannot be reliably blocked** by swallowing type-29 events. The spec treats them as **not suppressible**. Conflicts are therefore resolved by telling the user to disable the built-in gesture (§4).
- App-level gestures do get blocked inside apps: Safari back/forward swipes, pinch-zoom, rotate, and smart zoom.
- Keep the callback fast. A slow tap gets disabled by timeout and adds input latency everywhere. Use no logging inside the callback; increment atomic counters only.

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

- `IsSecureEventInputEnabled()` (Carbon) is polled at 1 Hz, but only while an action needs it. Its state is shown in the Playground header. Key actions are skipped with `secureInput` when it is on.
- "Ignore after typing" uses a listen-only `CGEventTap` on `keyDown`, which needs Input Monitoring. Each keydown writes a timestamp to an atomic. The engine reads that atomic through `EngineContext.lastKeyDown`.

## 6. Sleep/wake and device changes

| Event | Handling |
|---|---|
| `NSWorkspace.willSleepNotification` | Stop devices, end any session, clear claims |
| `NSWorkspace.didWakeNotification` | After 1 s: restart devices ([03 §5](03-touch-input.md#5-devicemanager-touchcore--systemintegration-glue)) and verify the event tap is enabled |
| `NSWorkspace.sessionDidResignActiveNotification` (fast user switching) | Pause the engine and the tap |
| `sessionDidBecomeActiveNotification` | Resume |
| IOKit hot-plug | Re-enumerate devices |
| Screen lock (`com.apple.screenIsLocked` distributed notification) | Pause actions. Recognition continues for the Playground only |

## 7. Frontmost app

`FrontmostAppObserver` listens to `NSWorkspace.didActivateApplicationNotification`. It emits the bundle ID to the engine context and to the Profiles "Active now" indicator.

## 8. Login item

- Use `SMAppService.mainApp.register()` / `unregister()`.
- Show the actual `status` in Settings, which can be `.requiresApproval`. In that case, show "Approve in System Settings ▸ General ▸ Login Items" with a button that calls `SMAppService.openSystemSettingsLoginItems()`.

## 9. Single instance and URL scheme

- **Single instance:** on launch, if another instance with the same bundle ID is running, activate it and quit.
- **URL scheme** `magictouch://`, used for automation and docs links:
  - `magictouch://toggle` toggles the global enable
  - `magictouch://pause?minutes=15` pauses
  - `magictouch://playground` opens the Playground
  - `magictouch://rule/<uuid>` opens the editor for a rule
  - `magictouch://import?url=…` asks for confirmation before importing

## 10. Privacy

- The app makes no network requests except Sparkle update checks. Sparkle's system profiling is **disabled**.
- Logs never contain AppleScript or shell sources at `info` level. They are included only at `debug`.
- The diagnostics export contains config (scripts redacted unless the user ticks "include scripts"), device info, OS version, the last 2 h of the unified log for the subsystem (`OSLogStore`), and the permission states.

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
