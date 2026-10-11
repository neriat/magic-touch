# Magic Touch — Specification

> **Magic Touch** is an open-source macOS menu-bar app that turns the trackpad into a programmable surface.
> Users define **rules**. A rule is a finger count, plus a zone of the trackpad, plus a gesture, mapped to an **action**.
> A live **Playground** shows every touch, zone and recognizer decision as it happens.

This document is the entry point. It is the source of truth for the coding agent that implements the app.
Each topic has its own document, listed in the [Document map](#6-document-map).

---

## 1. Vision

macOS ships with a fixed set of trackpad gestures, such as four fingers up for Mission Control or swiping between Spaces. Magic Touch lets users go further:

| Example the user wants | How Magic Touch expresses it |
|---|---|
| 3-finger **tap** → middle click | `fingers: 3, zone: whole pad, gesture: tap` → `mouseClick(middle)` |
| 2 fingers up/down in the **right 20%** → volume | `fingers: 2, zone: Right Edge, gesture: slide(vertical)` → `adjust(volume)` |
| 2 fingers up/down in the **left 20%** → launch an app | `fingers: 2, zone: Left Edge, gesture: swipe(up)` → `openApp(...)` |
| 4 fingers up / down / left / right → Mission Control / App Exposé / Spaces | `fingers: 4, gesture: swipe(dir)` → `system(missionControl)` and the other system commands |

The experience should feel native to macOS 26. It uses Liquid Glass, SF Symbols, standard menus and keyboard shortcuts, and is fully accessible. Gestures fire with low latency and stay reliable.

## 2. Goals

1. **Expressive rules.** Rules support 1–5 fingers, user-drawn zones, and these gesture types: tap, double-tap, long-press, swipe (4 or 8 directions), edge-swipe, continuous slide, pinch, rotate and tip-tap.
2. **Rich actions.** Actions include mouse buttons, keyboard shortcuts, media and system keys, Mission Control and Spaces, apps, files and URLs, Shortcuts, AppleScript, shell commands, window management, and macros.
3. **Testable by the user.** The Playground visualizes raw touches, zones and recognizer state. It has a dry-run mode and can record and replay sessions.
4. **Coexists with macOS.** Magic Touch detects conflicts with built-in gestures and suppresses system scrolling while a Magic Touch rule owns the touch.
5. **Per-app behavior.** Profiles can apply globally, or only to an include or exclude list of apps.
6. **Cheap to run.** Idle CPU is about 0%. Recognition latency is under one frame. Memory stays under 80 MB.
7. **Open source and shippable.** Builds are reproducible. CI, notarized DMGs, Sparkle auto-update and a Homebrew cask are all part of the project.

## 3. Non-goals for v1

- Mac App Store distribution. The app needs a private framework and must run without the sandbox.
- Magic Mouse gestures. The architecture keeps this possible, but v1 is trackpad-only.
- Force/pressure-based gestures beyond what macOS already offers.
- Guaranteed overriding of built-in Dock gestures (Mission Control and Spaces swipes). See [09](09-system-integration.md#4-coexisting-with-built-in-gestures).
- iOS/iPadOS, Windows, and cloud sync of rules. Users can import and export rule files instead.
- Telemetry. The app makes no network calls except Sparkle update checks.

## 4. Platform and tech stack

| Concern | Decision |
|---|---|
| OS | **macOS 26 (Tahoe) or later**, **Apple silicon (arm64) only**. Intel Macs are not supported |
| Language | **Swift 6** language mode with strict concurrency checking (`complete`) |
| UI | **SwiftUI**, with the Observation framework (`@Observable`) and Liquid Glass (`.glassEffect`, `GlassEffectContainer`). AppKit is used where SwiftUI has gaps: `NSStatusItem`, the HUD `NSPanel` and `NSEvent` |
| Touch input | Private **MultitouchSupport.framework**, loaded with `dlopen`/`dlsym` behind a C shim |
| Event synthesis and suppression | CoreGraphics `CGEvent` posting and `CGEventTap` |
| Window management | Accessibility API (`AXUIElement`) |
| Persistence | JSON files in `~/Library/Application Support/MagicTouch/` with a versioned schema |
| Login item | `SMAppService.mainApp` |
| Updates | **Sparkle 2** with EdDSA-signed appcast on GitHub Pages |
| Shortcut recorder | `sindresorhus/KeyboardShortcuts` (used for the recorder UI only) |
| Project generation | **XcodeGen** (`project.yml`). The Xcode project is generated and not committed |
| Modules | One local SPM package, `MagicTouchKit`, with several library targets. See [02](02-architecture.md) |
| Logging | `os.Logger`, subsystem `com.magictouch.app` |
| License | MIT |
| Bundle ID | `com.magictouch.app`. It is set in one place in `project.yml` |

## 5. Glossary

| Term | Meaning |
|---|---|
| **Device** | One multitouch surface: the built-in trackpad or a Magic Trackpad. |
| **Touch / contact** | One finger on the surface. It has a stable `id` for its lifetime. |
| **Frame** | One sample of all current touches on one device, at about 90–120 Hz. |
| **Session** | Everything from the first finger down to the last finger up on one device. Recognition happens per session. |
| **Zone** | A named, normalized rectangle on the trackpad, such as "Right Edge" = `x ∈ [0.8, 1.0]`. |
| **Gesture** | The motion pattern: tap, swipe, slide, pinch, and so on. |
| **Trigger** | Finger count, plus zone and zone mode, plus gesture, plus optional threshold overrides. |
| **Action** | What happens when a trigger is recognized. |
| **Rule** | A trigger and an action, plus a name, an enabled flag and a profile. |
| **Profile** | A group of rules with a scope (global, or specific apps). |
| **Recognizer** | A state machine that evaluates one rule's trigger against a session. |
| **Arbiter** | The component that decides which recognizer wins when several match. |
| **Claim** | When a recognizer becomes the likely winner, it claims the session. While a session is claimed, system scroll and gesture events are suppressed. |
| **Dry run** | A mode that recognizes and logs gestures but does not execute actions. |
| **Recording** | A serialized list of frames that can be replayed through the engine. Recordings are used as test fixtures. |

## 6. Document map

Read the documents in this order:

| # | Document | Contents |
|---|---|---|
| 01 | [Product](01-product.md) | Personas, user stories, features (MVP vs later), the default Starter Pack |
| 02 | [Architecture](02-architecture.md) | Modules, dependency rules, threading model, data flow, error handling |
| 03 | [Touch Input](03-touch-input.md) | MultitouchSupport bridge, device lifecycle, coordinate system |
| 04 | [Gesture Engine](04-gesture-engine.md) | Sessions, recognizers, thresholds, arbitration, suppression signalling |
| 05 | [Actions](05-actions.md) | Action catalog and exactly how each one is executed |
| 06 | [Data Model](06-data-model.md) | Swift types, JSON schema, storage, migrations, import and export |
| 07 | [UI / UX](07-ui-ux.md) | Screens, wireframes, menus, visual language, accessibility |
| 08 | [Playground](08-playground.md) | Live visualizer, dry run, gesture trainer, recording and replay |
| 09 | [System Integration](09-system-integration.md) | Permissions, event tap, conflicts with built-in gestures, sleep/wake, login item |
| 10 | [Build & Release](10-build-release.md) | Repo layout, XcodeGen, signing, notarization, Sparkle, Homebrew, CI |
| 11 | [Testing & Quality](11-testing-quality.md) | Unit, fixture and replay tests, performance budgets, manual QA matrix |
| 12 | [Roadmap](12-roadmap.md) | Milestones M0–M8 with acceptance criteria |

## 7. Key risks (summary)

| Risk | Mitigation |
|---|---|
| The private MultitouchSupport API could change or break in a future macOS release. | Isolate it in the `MTSBridge` target. Resolve symbols at runtime and validate struct size. Run a startup self-test. If touch input is unavailable, degrade gracefully with a clear UI message. See [03](03-touch-input.md#7-failure-modes). |
| Built-in gestures cannot be disabled through public API. | Detect conflicts by reading trackpad preferences, warn in the editor, and deep-link to System Settings. Suppress scroll and gesture events while a session is claimed. |
| The event tap gets disabled after a timeout. | Handle `tapDisabledByTimeout` and `tapDisabledByUserInput` by re-enabling the tap. Keep the tap callback O(1). |
| Secure Input (password fields) blocks synthetic key events. | Detect it with `IsSecureEventInputEnabled()`, show the state in the Playground and HUD, and skip key actions. |
| Accidental triggers, such as a palm while typing. | Palm rejection, an optional "ignore after typing" window, sensible default thresholds, and the Gesture Trainer for tuning. |
