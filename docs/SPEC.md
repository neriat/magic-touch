# Magic Touch — Specification

> **Magic Touch** is an open-source macOS app that turns the trackpad into a programmable surface.
> Users define **rules**. A rule is a finger count, plus a zone of the trackpad, plus a gesture, mapped to an **action**.
> **v1.0 is a headless gesture engine.** It is a background menu-bar agent that reads rules from a JSON file and runs actions when gestures happen. It comes with a CLI, `mtctl`, that validates, simulates, replays and diagnoses everything from the terminal.

This document is the entry point. It is the source of truth for the coding agent that implements the app.
Each topic has its own document, listed in the [Document map](#7-document-map).

---

## 1. Vision

macOS ships with a fixed set of trackpad gestures, such as four fingers up for Mission Control or swiping between Spaces. Magic Touch lets users go further:

| Example the user wants | How Magic Touch expresses it |
|---|---|
| 3-finger **tap** → middle click | `fingers: 3, zone: whole pad, gesture: tap` → `mouseClick(middle)` |
| 3-finger physical **click** → middle click (M7) | `fingers: 3, zone: whole pad, gesture: click` → `mouseClick(middle)` |
| 2 fingers up/down in the **right 20%** → volume | `fingers: 2, zone: Right Edge, gesture: slide(vertical)` → `adjust(volume)` |
| 2 fingers up/down in the **left 20%** → launch an app | `fingers: 2, zone: Left Edge, gesture: swipe(up)` → `openApp(...)` |
| 4 fingers up / down / left / right → Mission Control / App Exposé / Spaces | `fingers: 4, gesture: swipe(dir)` → `system(missionControl)` and the other system commands |

**What matters first is that gestures actually do things.** They must be recognized reliably and run their actions with low latency. The polished graphical experience (rule editor, zone drawing) is valuable, but it comes **after** a working core. Until then, the JSON config is the interface, and the log file and `mtctl` show what the app is doing.

## 2. Product phases

| Phase | What ships | User interface |
|---|---|---|
| **v1.0 — Headless core** | Touch input, the gesture engine, all actions, zones, continuous gestures, scroll suppression, per-app profiles, sleep/wake robustness, the release pipeline | `config.json` edited by hand, plus `mtctl` and a log file. A minimal menu bar (on/off, dry run, reload, open config, open log, recent triggers, issues) and an optional HUD toast |
| **Phase 2 — GUI (optional)** | Graphical rule editor, zone drawing tool, onboarding wizard, full menus | SwiftUI main window ([07](07-ui-ux.md)) |

## 3. Goals for v1.0

1. **It works.** Every rule in the config is recognized on a real trackpad and runs its action. This is the first acceptance bar for every milestone.
2. **Agent-verifiable.** Every milestone can be verified from the terminal, with no human and no GUI. `mtctl simulate --execute` drives synthetic gestures through the real engine and real actions, and effect probes confirm the result (volume changed, app launched, click posted). Hands-on trackpad checks are extra confirmation, not the primary proof. See [13](13-cli-and-verification.md).
3. **Expressive rules.** Rules support 1–5 fingers, zones, and these gesture types: tap, double-tap, long-press, swipe (4 or 8 directions), edge-swipe, continuous slide, pinch, rotate and tip-tap.
4. **Rich actions.** Actions include mouse buttons, keyboard shortcuts, media and system keys, Mission Control and Spaces, apps, files and URLs, Shortcuts, AppleScript, shell commands, window management, and macros.
5. **Transparent.** Every recognized gesture, every rejection reason and every action result goes to a plain-text log that you can `tail -f`. `mtctl doctor` explains permissions, devices and conflicts.
6. **Coexists with macOS.** Magic Touch detects conflicts with built-in gestures and suppresses system scrolling while a Magic Touch rule owns the touch.
7. **Per-app behavior.** Profiles can apply globally, or only to an include or exclude list of apps.
8. **Cheap to run.** Idle CPU is about 0%. Recognition latency is under one frame. Memory stays under 80 MB.
9. **Open source and shippable.** Builds are reproducible. CI, notarized DMGs, Sparkle auto-update and a Homebrew cask are all part of the project.

## 4. Non-goals for v1.0

- **A graphical rule editor, zone drawing tool or onboarding wizard.** These are Phase 2.
- **A Playground, live touch view or Gesture Trainer.** These are dropped from the product, in Phase 2 too. `mtctl simulate`, `replay` and `listen` and the activity log show what the engine sees and why a gesture did or did not fire.
- Mac App Store distribution. The app needs a private framework and must run without the sandbox.
- Magic Mouse gestures. The architecture keeps this possible, but v1 is trackpad-only.
- Force/pressure-based gestures beyond what macOS already offers, such as a deep press or pressure levels. A plain physical click is in scope (the click family, M7); Force Click is not.
- Guaranteed overriding of built-in Dock gestures (Mission Control and Spaces swipes). See [09](09-system-integration.md#4-coexisting-with-built-in-gestures).
- iOS/iPadOS, Windows, and cloud sync of rules.
- Telemetry. The app makes no network calls except Sparkle update checks.

## 5. Platform and tech stack

| Concern | Decision |
|---|---|
| OS | **macOS 26 (Tahoe) or later**, **Apple silicon (arm64) only**. Intel Macs are not supported |
| Language | **Swift 6** language mode with strict concurrency checking (`complete`) |
| App shape | A menu-bar agent (`LSUIElement`). v1.0 UI is the menu bar, and an optional HUD `NSPanel`. SwiftUI with Liquid Glass is used for the Phase 2 GUI |
| Configuration | `~/Library/Application Support/MagicTouch/config.json`, edited by hand, with a published JSON Schema. Changes are picked up live |
| CLI | **`mtctl`**, a package executable that shares the runtime with the app. See [13](13-cli-and-verification.md) |
| Touch input | Private **MultitouchSupport.framework**, loaded with `dlopen`/`dlsym` behind a C shim |
| Event synthesis and suppression | CoreGraphics `CGEvent` posting and `CGEventTap` |
| Window management | Accessibility API (`AXUIElement`) |
| Login item | `SMAppService.mainApp` |
| Updates | **Sparkle 2** with EdDSA-signed appcast on GitHub Pages |
| Shortcut recorder | `sindresorhus/KeyboardShortcuts`, linked since M0 and used since G5 for the global on/off shortcut (Settings ▸ General). The G1 rule editor records action shortcuts with its own `NSEvent` monitor, because they are stored in `config.json` as `keys`, not in `UserDefaults` |
| Project generation | **XcodeGen** (`project.yml`). The Xcode project is generated and not committed |
| Modules | One local SPM package, `MagicTouchKit`, with several library targets, including `MagicTouchRuntime`, the UI-free composition shared by the app and `mtctl`. See [02](02-architecture.md) |
| Logging | `os.Logger`, subsystem `com.magictouch.app`, plus a rotating plain-text log at `~/Library/Logs/MagicTouch/magictouch.log` |
| License | MIT |
| Bundle ID | `com.magictouch.app`. It is set in one place in `project.yml` |

## 6. Glossary

| Term | Meaning |
|---|---|
| **Device** | One multitouch surface: the built-in trackpad or a Magic Trackpad. |
| **Touch / contact** | One finger on the surface. It has a stable `id` for its lifetime. |
| **Frame** | One sample of all current touches on one device, at about 120 Hz while touching. |
| **Session** | Everything from the first finger down to the last finger up on one device. Recognition happens per session. |
| **Zone** | A named, normalized rectangle on the trackpad, such as "Right Edge" = `x ∈ [0.8, 1.0]`. |
| **Gesture** | The motion pattern: tap, swipe, slide, pinch, and so on. Since M7 also a physical click: click, double-click, long click. |
| **Press** | A physical click of the trackpad (the surface pressed down until it clicks), seen as a mouse down from the event tap while fingers touch the pad. The click-family gestures are made of presses ([04 §14](04-gesture-engine.md#14-physical-clicks-m7)). Not to be confused with the `mouseClick` **action**, which posts a click. |
| **Trigger** | Finger count, plus zone and zone mode, plus gesture, plus optional threshold overrides. |
| **Action** | What happens when a trigger is recognized. |
| **Rule** | A trigger and an action, plus a name, an enabled flag and a profile. |
| **Profile** | A group of rules with a scope (global, or specific apps). |
| **Recognizer** | A state machine that evaluates one rule's trigger against a session. |
| **Arbiter** | The component that decides which recognizer wins when several match. |
| **Claim** | When a recognizer becomes the likely winner, it claims the session. While a session is claimed, system scroll and gesture events are suppressed. |
| **Dry run** | A mode that recognizes and logs gestures but does not execute actions. |
| **Recording** | A serialized list of frames (`.mtrec`) that can be replayed through the engine. Recordings are used as test fixtures. |
| **Simulation** | Synthetic frames generated from a gesture description (the `TouchScript` DSL) and fed through the real engine, optionally executing the real actions. |
| **Effect probe** | A terminal command that proves an action really happened, such as reading the output volume before and after. |

## 7. Document map

Read the documents in this order. Documents marked **Phase 2** describe deferred GUI work; read them only for context unless a milestone says otherwise.

| # | Document | Contents |
|---|---|---|
| 01 | [Product](01-product.md) | Personas, user stories (v1.0 vs Phase 2), features, the default Starter Pack |
| 02 | [Architecture](02-architecture.md) | Modules, `MagicTouchRuntime`, dependency rules, threading model, data flow, logging |
| 03 | [Touch Input](03-touch-input.md) | MultitouchSupport bridge, device lifecycle, coordinate system, measured facts |
| 04 | [Gesture Engine](04-gesture-engine.md) | Sessions, recognizers, thresholds, arbitration, suppression signalling |
| 05 | [Actions](05-actions.md) | Action catalog and exactly how each one is executed |
| 06 | [Data Model](06-data-model.md) | Swift types, the `config.json` format and schema, storage, migrations |
| 07 | [UI / UX](07-ui-ux.md) | §0 is the v1.0 menu bar and HUD. The rest is **Phase 2** |
| 09 | [System Integration](09-system-integration.md) | Permissions, first launch, event tap, conflicts with built-in gestures, sleep/wake, login item |
| 10 | [Build & Release](10-build-release.md) | Repo layout, XcodeGen, signing, notarization, Sparkle, Homebrew, CI |
| 11 | [Testing & Quality](11-testing-quality.md) | Unit, simulation, fixture and end-to-end tests, performance budgets, manual QA |
| 12 | [Roadmap](12-roadmap.md) | Milestones, with acceptance criteria an agent can verify |
| 13 | [CLI & Verification](13-cli-and-verification.md) | `mtctl` commands, effect probes, the end-to-end script, the `.mtrec` recording format |

## 8. Key risks (summary)

| Risk | Mitigation |
|---|---|
| The private MultitouchSupport API could change or break in a future macOS release. | Isolate it in the `MTSBridge` target. Resolve symbols at runtime and validate struct size. Run a startup self-test. If touch input is unavailable, degrade gracefully, show an issue in the menu bar, and report it in `mtctl doctor`. See [03](03-touch-input.md#7-failure-modes). |
| Built-in gestures cannot be disabled through public API. | Detect conflicts by reading trackpad preferences, report them in `mtctl doctor` and `mtctl validate` and in the log, and deep-link to System Settings. Suppress scroll and gesture events while a session is claimed. |
| The event tap gets disabled after a timeout. | Handle `tapDisabledByTimeout` and `tapDisabledByUserInput` by re-enabling the tap. Keep the tap callback O(1). |
| Secure Input (password fields) blocks synthetic key events. | Detect it with `IsSecureEventInputEnabled()`, log it, report it in `doctor`, and skip key actions. |
| Accidental triggers, such as a palm while typing. | Palm rejection, an optional "ignore after typing" window, sensible default thresholds, and per-rule threshold overrides in the config. |
| Agents cannot touch the trackpad, so features could "pass" without working. | Simulation through the real engine plus effect probes ([13](13-cli-and-verification.md)). Recordings of real sessions as fixtures. A short hands-on checklist per milestone. |
