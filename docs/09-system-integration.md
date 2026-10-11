# 09 — System Integration

## 1. Permissions

| Permission | Why | Check | Request / deep link |
|---|---|---|---|
| **Accessibility** (required for most features) | Posting synthetic mouse and keyboard events, the active (filtering) CGEventTap, and AX window management | `AXIsProcessTrusted()` | `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])` once. After that, open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` |
| **Input Monitoring** (optional) | A listen-only keyboard tap for "ignore after typing". Also a fallback if a future macOS gates MultitouchSupport | `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` | `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)`. Then `…?Privacy_ListenEvent` |
| **Automation** (per target app) | AppleScript actions | Not queryable up front. Handle error `-1743` | Prompted by the system on first use. Deep link `…?Privacy_Automation` |

`PermissionCenter` (`@MainActor @Observable`):
- Publishes `accessibility`, `inputMonitoring: PermissionStatus`.
- Refreshes on `NSApplication.didBecomeActiveNotification`, and every 2 s while the Permissions or Onboarding UI is visible.
- When Accessibility changes to granted, it starts the event tap without needing a relaunch. On recent macOS the trust state sometimes needs a relaunch; if `CGEvent.tapCreate` returns nil while trusted, show "Relaunch to finish enabling" with a **Relaunch** button.
- **Development note:** each new debug build has a new code signature, which revokes Accessibility. Document the fix in CONTRIBUTING: sign debug builds with a stable "Apple Development" identity, and reset with `tccutil reset Accessibility com.magictouch.app` when needed.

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
