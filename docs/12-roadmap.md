# 12 — Roadmap & Milestones

Build the milestones **in order**. Each milestone ends with a green CI, a short demo note in `CHANGELOG.md` under "Unreleased", and all of its acceptance criteria (AC) checked.

---

## M0 — Scaffold & CI
**Tasks**
- Repo layout from [10 §1](10-build-release.md#1-repository-layout): `project.yml`, `Package.swift` with empty targets, Makefile, lint configs, LICENSE, CONTRIBUTING, issue and PR templates.
- `ci.yml` workflow.
- An app shell: a `MenuBarExtra` with Quit, and an empty main window with the sidebar sections as placeholders.

**AC**
- `make bootstrap generate build test lint` succeeds locally from a clean clone.
- CI is green on a PR.
- The app launches as a menu-bar app (no Dock icon), and the menu opens the main window.

## M1 — Touch input & raw visualizer
**Tasks**
- `CMultitouch` header, `MTSBridge` with dlopen loading, the layout sanity check, the callback table, and device enumeration.
- `TouchCore` types, `FrameRingBuffer`, `DeviceManager` (hot-plug and sleep/wake), and the `mtdump` CLI with `--record`.
- `TrackpadCanvas` (MagicTouchUI) drawing live fingers. A basic Playground screen with the mirror only.

**AC**
- `swift run mtdump` prints frames when you touch the trackpad. The coordinates match [03 §4](03-touch-input.md#4-coordinate-system): bottom-left is (0,0).
- The Playground shows fingers with IDs and trails at the display refresh rate. Idle CPU is about 0% when not touching.
- A Magic Trackpad connected or disconnected while running appears or disappears within 2 s. The device keeps working after sleep/wake.
- The `.mtrec` recording format is written and read (round-trip test).

## M2 — Gesture engine: core
**Tasks**
- `ConfigModel` types (rules, zones, gestures; actions as types only).
- `GestureEngine`: sessions, settling, features, candidate filter, the **tap, double-tap, long-press, swipe (4 and 8 directions) and edge-swipe** recognizers, the arbiter, and `ClaimState`.
- The `TouchScript` DSL, `EngineHarness`, and the test cases from [11 §3](11-testing-quality.md#3-required-engine-test-cases-minimum) for these gestures.
- The Playground recognizer panel and event log. Rules come from a hard-coded test config.

**AC**
- All engine tests pass with ≥ 90% line coverage in `GestureEngine`.
- In the Playground, with a hard-coded "3-finger tap" rule, the log shows "✅ recognized" on a tap, and "✕ moved X% > 3%" when moving.
- Engine `process` p99 < 200 µs with 50 rules (benchmark test).

## M3 — Actions core
**Tasks**
- `ActionKit`: the dispatcher, `EventPoster` (live and recording), and these actions: mouseClick, keyShortcut, systemKey, adjust, stepped, system commands with `DockBridge` and fallbacks, openApp/URL/File, shortcut, appleScript, shell, window, sequence, none.
- `PermissionCenter` (Accessibility check and request), and a basic Permissions screen.
- Wire the pipeline: engine → dispatcher.
- HUD (basic) and haptics.

**AC**
- With the hard-coded rules: a 3-finger tap middle-clicks (it opens a link in a new tab in Safari), and a 4-finger swipe up opens Mission Control.
- Volume keys show the native volume HUD.
- Unit tests assert the `SyntheticEvent`s for every action type.
- Without Accessibility, actions are skipped with a visible issue, and the app does not crash.

## M4 — Config store & Rule editor
**Tasks**
- `ConfigStore`: load, save, debounce, file watching, validation, migration scaffold, and backups. The JSON Schema file.
- Rules list and rule inspector ([07 §3](07-ui-ux.md#3-main-window)): the finger picker, zone picker (presets only), gesture picker with animated previews, action picker with all field editors, the shortcut recorder and the app picker.
- Undo, the dry-run-by-default flow with Go Live, and the Starter Pack.
- Import and export of `.magictouch` files, including the script review sheet.

**AC**
- The user can create the 4 example rules from the original request entirely in the UI. They persist across relaunch, and each one works.
- Hand-editing `config.json` while the app runs is reflected within 1 s. An invalid edit shows an issue, and the app keeps the last valid rules.
- Export → delete all → import restores an identical config.

## M5 — Zones, continuous gestures & suppression
**Tasks**
- The Zones screen with the drawing and resizing editor, snapping, and live fingers.
- Custom zones in the rule editor.
- Recognizers: **slide, pinch, rotate (discrete and continuous), and tip-tap**. Zone modes start, stay and centroid.
- `EventSuppressor` (the CGEventTap) with claim handling, momentum suppression, click suppression, re-enable on timeout, and the leak counter.
- `SystemGestureReader` and `ConflictAnalyzer`, with editor warnings.

**AC**
- **Volume Strip:** 2 fingers sliding in the right 20% changes the volume in steps, with the native HUD. The page under the cursor does **not** scroll (leak counter ≤ 1 per session). Two-finger scroll elsewhere still works normally.
- **Left-edge 2-finger swipe up** launches the chosen app without scrolling the page.
- Conflict warnings appear for the scenarios in [04 §9](04-gesture-engine.md#9-static-conflict-analysis-used-by-the-editor).
- Tests cover every new recognizer.

## M6 — Playground complete & Gesture Trainer
**Tasks**
- The full Playground ([08](08-playground.md)): all overlays, the not-candidates list, dry-run default while focused, device picker, and stats header.
- Recording and replay with a scrubber. "Save as Test Fixture". Fixture replay tests in CI.
- Gesture Trainer, with stats, suggestions and live threshold sliders.
- New Rule sheet with **capture mode** ([07 §3.3](07-ui-ux.md#33-new-rule-sheet-quick-path)).

**AC**
- A recorded session replayed in the Playground produces the same log as live.
- At least 10 real fixtures are committed (one per gesture family) and pass in CI.
- In capture mode, a 2-finger slide on the right edge is suggested as "Slide vertical · Right Edge" in the top 1.
- The Trainer shows the success rate and miss reasons. Applying a suggested threshold persists it.

## M7 — Profiles, onboarding, settings & polish
**Tasks**
- The Profiles screen, `FrontmostAppObserver`, and app-scoped resolution with shadowing.
- Onboarding flow ([07 §7](07-ui-ux.md#7-permissions-screen-and-onboarding)), and all Settings sections.
- Launch at login, the global pause shortcut, the URL scheme, and single instance.
- Full menus ([07 §9](07-ui-ux.md#9-menus)), the HUD continuous variant, the app icon, and the Gesture Cheat Sheet.
- Accessibility pass, String Catalog, Reduce Motion and Reduce Transparency.
- Diagnostics export.

**AC**
- A Safari-only profile's "3-finger swipe down → ⌘W" works only in Safari.
- Fresh install: onboarding gets the user from zero to a working Middle Click in under 2 minutes.
- Every menu item works and enables or disables correctly. VoiceOver can create a rule.

## M8 — Release pipeline & 1.0
**Tasks**
- Sparkle integration, signing, notarization scripts, `release.yml`, the appcast on Pages, and the Homebrew tap and cask.
- The docs site (user guide: getting started, gestures reference, actions reference, FAQ on conflicts and permissions).
- Run the full manual QA matrix ([11 §5](11-testing-quality.md#5-manual-qa-matrix-release-checklist)).

**AC**
- Pushing tag `v1.0.0` produces a notarized and stapled DMG on GitHub Releases, an updated appcast, and an updated cask, with no manual steps.
- `brew install --cask neriat/tap/magic-touch` installs and launches the app. A Sparkle update from `v0.9.x` to `v1.0.0` works.
- All performance budgets in [11 §6](11-testing-quality.md#6-performance-budgets-enforced-by-tests-where-possible) are met.

---

## Post-1.0 backlog (not in scope)
- Drawn-shape gestures (letters and circles) using a $1/$P recognizer
- Magic Mouse support (MultitouchSupport exposes it too)
- Per-display and per-Space profiles
- Non-rectangular zones
- External display brightness over DDC
- Plugin actions (a scriptable action bundle API)
- iCloud Drive sync of the config file
