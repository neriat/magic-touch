# 01 — Product

## 1. Personas

| Persona | Needs |
|---|---|
| **Power user / developer** | Middle click for browser tabs, quick volume control, launching tools, window snapping, and running scripts. Gestures stay out of the way while typing. |
| **Laptop-only user** | No external mouse, so they need extra "buttons" (middle click and back/forward) from the trackpad. |
| **Creative / media user** | Continuous controls such as volume, brightness and zoom on the trackpad edges. Different gestures per app, for example in Final Cut or Figma. |
| **Accessibility-minded user** | Larger, simpler gestures, mapped to complex shortcuts. Configurable thresholds and long-press alternatives to fast swipes. |

## 2. User stories

Each story has an ID. The roadmap in [12](12-roadmap.md) references these IDs.

### Rules and gestures
- **US-01** As a user, I can create a rule by choosing a finger count, a zone, a gesture and an action, without editing files.
- **US-02** I can draw a zone by dragging on a trackpad-shaped canvas, and resize or move it with handles.
- **US-03** I can pick preset zones: Left/Right/Top/Bottom Edge (20%), the four Corners (25% × 25%), Left/Right Half, Center, and Whole Pad.
- **US-04** I can choose a gesture type and see an animated preview of how to perform it.
- **US-05** I can bind a continuous slide, such as 2 fingers on the right edge, to volume, brightness, scroll or zoom. The value changes in steps as I slide.
- **US-06** I can enable or disable a single rule or the whole app instantly from the menu bar.
- **US-07** I can tune thresholds globally or per rule, such as swipe distance, tap time and long-press time.
- **US-08** The editor warns me when a rule conflicts with another rule or with a built-in macOS gesture, and offers a fix.

### Actions
- **US-10** I can map a gesture to a mouse click: left, middle, right, back (button 4), or forward (button 5).
- **US-11** I can map a gesture to a keyboard shortcut by recording it.
- **US-12** I can map a gesture to system functions: Mission Control, App Exposé, Show Desktop, Apps (Launchpad), Notification Center, Spotlight, next/previous Space, and Lock Screen.
- **US-13** I can map a gesture to opening an app, file, folder or URL.
- **US-14** I can map a gesture to a Shortcuts shortcut, an AppleScript or a shell command.
- **US-15** I can map a gesture to window management: left/right half, maximize, center, or next display.
- **US-16** I can chain several actions into one macro.

### Testing and visualization
- **US-20** I can open the Playground and see my fingers on a live trackpad mirror, with zones overlaid.
- **US-21** The Playground tells me which rule my gesture triggered, or why nothing triggered.
- **US-22** I can turn on dry-run mode so I can practice without running actions.
- **US-23** I can practice a single rule in the Gesture Trainer and see a success rate and the reasons for misses.
- **US-24** I can record a gesture session and replay it, and export it to attach to a bug report.
- **US-25** I can see an optional on-screen HUD when a gesture fires.

### Profiles and system
- **US-30** I can create a profile that applies only to specific apps. Its rules then override global rules when that app is frontmost.
- **US-31** First launch guides me through the permissions the app needs, explains why, and confirms when each is granted.
- **US-32** The app can launch at login and lives in the menu bar. A Dock icon is optional.
- **US-33** I can import and export my rules as a `.magictouch` file.
- **US-34** The app updates itself through Sparkle.
- **US-35** I can export a diagnostics bundle (logs, config and device info) for bug reports.

## 3. Feature scope

| Feature | MVP (v1.0) | Later (v1.x+) |
|---|---|---|
| Fingers 1–5 | ✅ | |
| Zones: presets and custom rectangles | ✅ | Non-rectangular zones (ellipse, polygon) |
| Tap, double-tap, long-press | ✅ | Triple-tap |
| Swipe (4 directions), 8 directions | ✅ | |
| Edge-swipe (start at edge, move inward) | ✅ | |
| Continuous slide (vertical/horizontal) | ✅ | 2D slide (XY pad) |
| Pinch in/out, rotate CW/CCW | ✅ | |
| Tip-tap (one finger rests, another taps left/right) | ✅ | |
| Drawn shapes (letters, circles) | | ✅ |
| Actions listed in [05](05-actions.md) | ✅ | Plugin actions |
| Per-app profiles | ✅ | Per-display / per-Space profiles |
| Playground: mirror, log, dry-run, recognizer panel | ✅ | |
| Gesture Trainer | ✅ | |
| Record/replay | ✅ | |
| HUD and haptic feedback | ✅ | Custom HUD themes |
| Multiple trackpads, chosen per rule | ✅ (global "any device") | Rules limited to one device |
| Magic Mouse | | ✅ |
| Localization | English only; all strings go in String Catalogs | Further languages |

## 4. Starter Pack (default rules on first run)

On first launch, onboarding offers the **Starter Pack**. Rules that conflict with the user's current built-in gesture settings are added **disabled**, with a conflict badge. See [09 §4](09-system-integration.md#4-coexisting-with-built-in-gestures).

| # | Name | Trigger | Action | Enabled by default |
|---|---|---|---|---|
| 1 | Middle Click | 3 fingers, Whole Pad, tap | Mouse: middle click | ✅ (unless "Look up" 3-finger tap is on) |
| 2 | Volume Strip | 2 fingers, Right Edge, slide vertical, step 4% | Adjust: volume (up = louder) | ✅ |
| 3 | Brightness Strip | 2 fingers, Left Edge, slide vertical, step 4% | Adjust: display brightness | ❌ (example) |
| 4 | Launch Terminal | 2 fingers, Left Edge, swipe up | Open app: Terminal | ❌ (example) |
| 5 | Mission Control | 4 fingers, Whole Pad, swipe up | System: Mission Control | ❌ (built-in duplicates it) |
| 6 | App Exposé | 4 fingers, Whole Pad, swipe down | System: App Exposé | ❌ |
| 7 | Next Space | 4 fingers, Whole Pad, swipe left | System: next Space | ❌ |
| 8 | Previous Space | 4 fingers, Whole Pad, swipe right | System: previous Space | ❌ |
| 9 | Close Tab | 3 fingers, Top Edge, swipe down | Shortcut: ⌘W | ❌ |
| 10 | Back / Forward | 3 fingers, Whole Pad, tip-tap left/right | Mouse button 4 / 5 | ❌ |

Rules 5–8 reproduce the built-in behavior, so users can turn off the macOS versions and customize Magic Touch's versions instead, for example by limiting them to a zone. The JSON for these rules is in [06 §6](06-data-model.md#6-example-config).

## 5. UX principles

1. **Show, don't tell.** Every trigger has a visual: the zone on the pad, finger dots and a motion arrow.
2. **Feedback is immediate.** The Playground reacts within one frame. The HUD and haptics confirm that a gesture fired.
3. **Safe by default.** New rules start in **dry run**, and the editor offers "Test this rule" before enabling it.
4. **Explain failures.** "Didn't fire: moved 9% (needs 12%)" is better than silence.
5. **Native look.** Use system controls, SF Symbols, Liquid Glass, standard menus, ⌘-shortcuts, and both light and dark mode.
