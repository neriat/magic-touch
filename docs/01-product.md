# 01 — Product

## 1. Personas

| Persona | Needs |
|---|---|
| **Power user / developer** | Middle click for browser tabs, quick volume control, launching tools, window snapping, and running scripts. Gestures stay out of the way while typing. Comfortable editing a JSON file and using a CLI. |
| **Laptop-only user** | No external mouse, so they need extra "buttons" (middle click and back/forward) from the trackpad. |
| **Creative / media user** | Continuous controls such as volume, brightness and zoom on the trackpad edges. Different gestures per app, for example in Final Cut or Figma. |
| **Accessibility-minded user** | Larger, simpler gestures, mapped to complex shortcuts. Configurable thresholds and long-press alternatives to fast swipes. |

v1.0 targets the first three personas through the config file and `mtctl`. The graphical editor that makes the app approachable for everyone is Phase 2.

## 2. User stories

Each story has an ID and a phase. **Core** stories ship in v1.0. **Phase 2** stories need the GUI and are deferred. The roadmap in [12](12-roadmap.md) references these IDs.

### Rules, configuration and gestures
| ID | Story | Phase |
|---|---|---|
| US-01 | As a user, I can define a rule in `config.json` by choosing a finger count, a zone, a gesture and an action. | Core |
| US-02 | I can define custom zones as normalized rectangles in the config. | Core |
| US-03 | I can refer to preset zones by name: Left/Right/Top/Bottom Edge (20%), the four Corners (25% × 25%), Left/Right Half, Center, and Whole Pad. | Core |
| US-05 | I can bind a continuous slide, such as 2 fingers on the right edge, to volume, brightness, scroll or zoom. The value changes in steps as I slide. | Core |
| US-06 | I can enable or disable the whole app instantly from the menu bar, and a single rule with `"enabled": false` in the config. | Core |
| US-07 | I can tune thresholds globally or per rule in the config, such as swipe distance, tap time and long-press time. | Core |
| US-08 | `mtctl validate` and `mtctl doctor` warn me when a rule conflicts with another rule or with a built-in macOS gesture, and tell me how to fix it. | Core |
| US-40 | When I save `config.json`, the running app picks up the change within a second. If the file is invalid, the app keeps the last valid rules and tells me what's wrong. | Core |
| US-41 | `mtctl validate` checks my config and prints clear errors with the rule name and field. | Core |
| US-42 | A log file shows every gesture that fired, every candidate that didn't fire and why, and every action result. | Core |
| US-43 | `mtctl simulate "3-finger tap"` shows me which rule would fire, and `--execute` actually runs it, so I can test a rule without touching the trackpad. | Core |
| US-44 | `mtctl listen` prints what the engine recognizes while I use the trackpad, without running actions. | Core |
| US-04 | I can choose a gesture type in an editor and see an animated preview of how to perform it. | Phase 2 |
| US-09 | I can draw a zone by dragging on a trackpad-shaped canvas, and resize or move it with handles. | Phase 2 |

### Actions (all Core)
- **US-10** I can map a gesture to a mouse click: left, middle, right, back (button 4), or forward (button 5).
- **US-11** I can map a gesture to a keyboard shortcut. In v1.0 it's written in the config as a readable string such as `"cmd+shift+t"`. Phase 2 adds a recorder.
- **US-12** I can map a gesture to system functions: Mission Control, App Exposé, Show Desktop, Apps (Launchpad), Notification Center, Spotlight, next/previous Space, and Lock Screen.
- **US-13** I can map a gesture to opening an app, file, folder or URL.
- **US-14** I can map a gesture to a Shortcuts shortcut, an AppleScript or a shell command.
- **US-15** I can map a gesture to window management: left/right half, maximize, center, or next display.
- **US-16** I can chain several actions into one macro.
- **US-17** `mtctl run-action` runs any action immediately, so I can check that it works on my Mac before binding it to a gesture.

### Testing and visualization
| ID | Story | Phase |
|---|---|---|
| US-22 | I can turn on dry-run mode (menu bar, or `"dryRun": true` on a rule) so gestures are recognized and logged without running actions. | Core |
| US-24 | I can record a gesture session (`mtctl dump --record`) and replay it (`mtctl replay`), and attach it to a bug report. | Core |
| US-25 | I can see an optional on-screen HUD when a gesture fires. | Core |
| US-26 | I can open a live view of my fingers on the trackpad from the menu bar. This is the existing M1 view, unchanged. | Core |
| US-20 | I can open a full Playground with zones overlaid and recognizer state. | Phase 2 |
| US-21 | The Playground tells me visually which rule my gesture triggered, or why nothing triggered. (In v1.0 the log file and `mtctl listen` answer this.) | Phase 2 |
| US-23 | I can practice a single rule in the Gesture Trainer and see a success rate and the reasons for misses. | Phase 2 |

### Profiles and system
| ID | Story | Phase |
|---|---|---|
| US-30 | I can create a profile that applies only to specific apps. Its rules then override global rules when that app is frontmost. | Core |
| US-31 | On first launch, the app asks for Accessibility, writes a default config, and tells me where it is. `mtctl doctor` shows what's missing. | Core |
| US-32 | The app can launch at login and lives in the menu bar. | Core |
| US-34 | The app updates itself through Sparkle. | Core |
| US-35 | I can export a diagnostics bundle (`mtctl doctor --export`) with logs, config and device info for bug reports. | Core |
| US-33 | I can import and export rules through the GUI. (In v1.0, copying `config.json` is the import/export.) | Phase 2 |
| US-36 | A first-launch wizard guides me through permissions and the Starter Pack. | Phase 2 |

## 3. Feature scope

| Feature | v1.0 (core) | Phase 2 / later |
|---|---|---|
| Fingers 1–5 | ✅ | |
| Zones: presets and custom rectangles in config | ✅ | Drawing zones in a GUI; non-rectangular zones |
| Tap, double-tap, long-press | ✅ | Triple-tap |
| Swipe (4 directions), 8 directions, edge-swipe | ✅ | |
| Continuous slide (vertical/horizontal) | ✅ | 2D slide (XY pad) |
| Pinch in/out, rotate CW/CCW, tip-tap | ✅ | |
| Drawn shapes (letters, circles) | | ✅ |
| Actions listed in [05](05-actions.md) | ✅ | Plugin actions |
| Per-app profiles | ✅ | Per-display / per-Space profiles |
| `config.json` with live reload and JSON Schema | ✅ | |
| `mtctl` CLI: validate, simulate, replay, run-action, listen, doctor, watch-events, dump | ✅ | |
| Activity log file | ✅ | |
| Minimal menu bar, HUD and haptic feedback | ✅ | Custom HUD themes |
| Live finger view (M1, frozen) | ✅ | |
| Rule editor, zone tool, Playground panels, Trainer, capture mode, onboarding wizard | | ✅ Phase 2 |
| Multiple trackpads (rules apply to any device) | ✅ | Rules limited to one device |
| Magic Mouse | | ✅ |
| Localization | English only | Further languages |

## 4. Starter Pack (default config)

On first launch, if `config.json` does not exist, the app writes this rule set as the default config. Rules that conflict with the user's current built-in gesture settings are written with `"enabled": false`, and the conflict is logged with a fix hint. See [09 §4](09-system-integration.md#4-coexisting-with-built-in-gestures).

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
| 10 | Back / Forward | 2 fingers (one rests, one taps), Whole Pad, tip-tap left/right | Mouse button 4 / 5 | ❌ |

Rule 10 is written as two rules, "Back" (tip-tap left → `mouseClick(back)`, button number 3) and "Forward" (tip-tap right → `mouseClick(forward)`, button number 4), because a rule has one trigger.

Rules 5–8 reproduce the built-in behavior, so users can turn off the macOS versions and customize Magic Touch's versions instead, for example by limiting them to a zone. The JSON for these rules is in [06 §6](06-data-model.md#6-example-config).

Rules whose gesture type is not implemented yet in the current milestone (for example slide before M4) are still written to the config. The engine skips them and logs why. Since M4 every Starter Pack gesture runs; `ConflictAnalyzer` decides which rules duplicate an enabled built-in gesture Magic Touch can't suppress, and those are written disabled with a log line ([09 §11](09-system-integration.md#11-implementation-notes-m4)). A tip-tap's finger count includes the resting finger, so Back/Forward are 2-finger rules.

## 5. UX principles

1. **Working beats pretty.** A gesture that reliably runs its action is worth more than any screen. No GUI work happens before the core works.
2. **Explain failures.** "Didn't fire: moved 9% (needs 12%)" in the log is better than silence.
3. **Every behavior is checkable from the terminal.** If something can only be verified by looking at a window, add a log line or an `mtctl` output for it.
4. **Safe by default.** Dry run exists at app, rule and CLI level. `mtctl simulate` is a dry run unless `--execute` is given.
5. **Native where there is UI.** The menu bar uses standard menus, SF Symbols and keyboard shortcuts. The HUD respects Reduce Motion and Reduce Transparency.
