# 12 — Roadmap & Milestones

**Direction: headless core first.** v1.0 is a menu-bar agent driven by `config.json` and verified through `mtctl`. GUI work (rule editor, zone tool, onboarding wizard) is Phase 2, after the core works.

Build the milestones **in order**. Each milestone ends with:
- green CI
- a short entry in `CHANGELOG.md` under "Unreleased"
- every acceptance criterion (AC) checked, with evidence in the PR
- **from M3 on, agent-run end-to-end verification:** the output of `scripts/e2e.sh` (see [13 §6](13-cli-and-verification.md#6-end-to-end-script-scriptse2esh)) pasted in the PR. Checks that need real fingers go in a short "hands-on" list for the human. They confirm the result; they are never the only proof.

---

## M0 — Scaffold & CI ✅ (merged)
Repo layout, XcodeGen project, `MagicTouchKit` package with empty targets, Makefile, lint, CI, and the menu-bar app shell.

## M1 — Touch input ✅ (merged)
MultitouchSupport bridge, `TouchCore` types, `DeviceManager` (hot-plug, sleep/wake), the `.mtrec` format, `mtdump`, and a basic live finger view. The live view was dropped in M5, together with the planned Playground and Gesture Trainer; `mtctl` and the activity log replace them.

## M2 — Gesture engine core ✅ (merged)
**Tasks**
- `ConfigModel` types ([06 §2](06-data-model.md#2-swift-model-configmodel)).
- `GestureEngine`: sessions, settling, palm rejection, candidate filter, the **tap, double-tap, long-press, swipe (4- and 8-way) and edge-swipe** recognizers, the arbiter, claims and dry run ([04](04-gesture-engine.md)).
- The `TouchScript` DSL and `EngineHarness`, with the [11 §3](11-testing-quality.md#3-required-engine-test-cases-minimum) cases for these gestures.
- The app feeds live frames to the engine with a **hard-coded rule set** and logs every recognized gesture and failure reason with `os.Logger` (category `engine`). No actions yet.

**AC**
- All engine tests pass, with ≥ 90% line coverage in `GestureEngine`.
- Engine `process` p99 < 200 µs with 50 rules (benchmark test).
- Hands-on: `log stream --level info --predicate 'subsystem == "com.magictouch.app" AND category == "engine"'` shows "recognized" for a 3-finger tap, and a failure reason when the fingers move during the tap.

## M3 — It works end to end ⭐ (in review)
The milestone where Magic Touch becomes useful: real gestures run real actions, driven by `config.json`.

**Tasks**
- **`ConfigStore`:**
  - load, validate, atomic save, file watching with live reload, backups, and the migration scaffold
  - the JSON Schema file
  - the Starter Pack written as the default config on first launch ([01 §4](01-product.md#4-starter-pack-default-config))
  - the readable shortcut syntax (`"keys": "cmd+shift+t"`)
- **`ActionKit` with every action** in [05](05-actions.md), except the continuous `adjust` stepping, which is M4:
  - mouse, keys, system keys, system commands (with `DockBridge` and fallbacks)
  - open app, URL and file
  - Shortcuts, AppleScript, shell
  - window management, sequence, none
- **`MagicTouchRuntime`** ([02 §3](02-architecture.md#3-composition-root-magictouchruntime)) with `ActivityLog` (log file, recent triggers, issues) and the status file ([13 §5](13-cli-and-verification.md#5-app-status-file)). The app target becomes a thin wrapper around it.
- **`PermissionCenter`:** the Accessibility check and prompt on first launch, and issues for missing permissions ([09 §1](09-system-integration.md#1-permissions)).
- **The v1.0 menu bar** ([07 §0](07-ui-ux.md#0-v10-user-interface-menu-bar-and-hud)), the HUD toast and haptics.
- **`mtctl`** with `validate`, `init`, `run-action`, `simulate`, `replay`, `listen`, `doctor`, `watch-events` and `dump`. The `TouchScript` DSL moves to its own library target.
- **`make dev-cert`**: a stable local signing identity, so the app's Accessibility grant survives rebuilds ([09 §1.2](09-system-integration.md#12-stable-signing-for-development-important)). **`make grant`** / `mtctl doctor --fix` walks the user through the grant.
- **`scripts/e2e.sh`** with the M3 cases ([13 §6](13-cli-and-verification.md#6-end-to-end-script-scriptse2esh)), and `scripts/e2e-config.json`.

**AC (agent-verified)**
- `mtctl validate` passes on the default config. It fails with exit code 2 and a clear message on a config with a broken rule, and the app keeps running with the last valid rules.
- `mtctl run-action` works for every action type with an effect probe ([13 §3](13-cli-and-verification.md#3-effect-probes)). At minimum: middle click, ⌘W, volume up, open Terminal, a shell marker file, an AppleScript marker file, and left-half window.
- `scripts/e2e.sh` passes. It covers the user's original examples:
  - **3-finger tap → middle click** (watch-events shows `otherMouseDown/Up` button 2)
  - **4-finger swipe up / down / left / right → Mission Control / App Exposé / next and previous Space** (watch-events shows the posted command)
  - **2-finger swipe up in Left Edge → open an app** (`pgrep` finds it)
- Editing `config.json` while the app runs takes effect within 1 s. The log shows `CONFIG Reloaded`.
- `mtctl doctor` reports permissions, devices and the config correctly, including a missing Accessibility grant.

**Hands-on (human)**
- First: `make dev-cert`, then `make grant` (grant Accessibility to Magic Touch once).
- With the app running and Accessibility granted:
  - a 3-finger tap on a Safari link opens it in a new tab
  - a 4-finger swipe up opens Mission Control (if the built-in gesture is off)
  - each of these appears as `FIRED` in `~/Library/Logs/MagicTouch/magictouch.log`

## M4 — Zones, continuous gestures & scroll suppression
**Tasks**
- Recognizers: **slide, pinch and rotate (discrete and continuous), and tip-tap**. Zone modes `start`, `stay` and `centroid`.
- Continuous actions: `adjust` (volume, brightness, keyboard backlight, scroll, zoom, tabs, Spaces) and `stepped`.
- **`EventSuppressor`** (the CGEventTap, [09 §3](09-system-integration.md#3-event-tap-eventsuppressor)): claims, momentum suppression, click suppression, re-enable on timeout, and the leak counter in the status file.
- `SystemGestureReader` and `ConflictAnalyzer`, reported by `mtctl validate`, `mtctl doctor` and the log.
- New e2e cases.

**AC (agent-verified)**
- `mtctl simulate "2-finger slide up 25%" --zone "Right Edge" --execute` raises the output volume by about 6 steps. The volume probe confirms it. Sliding down lowers it.
- Pinch, rotate and tip-tap rules fire in `simulate` with the expected direction, and tests cover every new recognizer.
- `mtctl validate` reports the conflict scenarios in [04 §9](04-gesture-engine.md#9-static-conflict-analysis-used-by-the-editor) against the current system gesture settings.
- `scripts/e2e.sh` passes with the new cases.

**Hands-on (human)**
- **Volume strip:** 2 fingers sliding in the right 20% change the volume in steps, with the native HUD. The page under the cursor does **not** scroll: `mtctl doctor` shows the leak counter at ≤ 1 per session. Normal 2-finger scrolling elsewhere still works.

## M5 — Profiles & system robustness
**Tasks**
- Per-app profiles: `FrontmostAppObserver`, app-scoped resolution with shadowing, and disable-in-apps ([04 §8](04-gesture-engine.md#8-context-frontmost-app-and-profiles)).
- Launch at login, single instance, the URL scheme (toggle, pause, reload), and pause with a timer.
- Hardening:
  - sleep/wake and hot-plug, including a watchdog that uses event-tap activity
  - fast user switching and screen lock
- Ignore-after-typing (Input Monitoring) and Secure Input handling.
- `mtctl doctor --export` diagnostics bundle.

**AC (agent-verified)**
- `mtctl simulate` with a `--frontmost com.apple.Safari` override fires a Safari-only rule, and does not fire it with another bundle ID.
- `open magictouch://pause?minutes=1` → the status file shows paused, and simulated gestures don't fire in the app.
- Unit tests cover profile resolution, the pause timer and the secure-input skip.

**Hands-on (human)**
- A Safari-only "3-finger swipe down → ⌘W" works only in Safari.
- Gestures keep working after sleep/wake and after reconnecting a Magic Trackpad.

## M6 — Release pipeline & 1.0 (headless)
**Tasks**
- Sparkle integration, signing and notarization scripts, `release.yml`, the appcast on Pages, and the Homebrew tap and cask ([10](10-build-release.md)).
- User docs: getting started, a config reference generated from the schema, the `mtctl` reference, and an FAQ on permissions and conflicts.

**AC**
- Pushing tag `v1.0.0` produces a notarized and stapled DMG, an updated appcast and an updated cask. This requires the Apple Developer secrets. Without them, the workflow is complete, but it is validated only with a dry-run job that builds an unsigned DMG.
- All performance budgets in [11 §6](11-testing-quality.md#6-performance-budgets-enforced-by-tests-where-possible) are met.

**As built (M6).** The pipeline is complete ([10 §6–§8](10-build-release.md#6-signing-and-notarization-release)); the one-time setup a real signed release needs is [10 §10](10-build-release.md#10-one-time-setup-for-real-releases). Until then the AC is met by the `release.yml` dry-run job (unsigned DMG artifact; it also runs on pull requests that touch the pipeline). Budgets are measured with `mtctl bench` and on the installed app ([11 §6](11-testing-quality.md#6-performance-budgets-enforced-by-tests-where-possible)). Additions: `make install`, `make bench`, `make docs`, and the Launch at Login status fix ([09 §8](09-system-integration.md#8-login-item)).

---

## Phase 2 — GUI (optional, after 1.0)
Built only after v1.0 ships. Each item is its own milestone:
- **G1** Rule list and rule editor (reads and writes `config.json` through `ConfigStore`) ([07 §3](07-ui-ux.md#3-main-window)) ✅ (in review)

  **As built (G1).** The main window opens from **Edit Rules… (⌘,)**: profiles in the sidebar, the rules list (badges, search, multi-select, context menu, drag to reorder and to move between profiles, Starter Pack empty state) and the rule editor (every trigger and action field, a numeric zone editor, feedback and thresholds, conflicts with fixes, Test This Rule, Run Action Now, New Rule in dry run with Go Live). The logic lives in the new `RuleEditing` package target ([02 §2](02-architecture.md#2-modules)). GUI saves edit `config.json` in place and keep hand edits intact ([06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1)), which replaces the v1 rule that the app never rewrites a user-edited file. Deviations are listed in the **As built (G1)** notes of [07](07-ui-ux.md): no trackpad canvas or zone drawing (G2), no New Rule sheet, no import/export, "Test this rule" simulates the gesture instead of waiting for a real one.

  **Verification.** Swift Testing covers the editing layer (byte-for-byte round trips of every rule of `scripts/e2e-config.json`, a hand-written fixture and the Starter Pack; every action and gesture type; refused edits; undo; external edits), the presentation helpers, the shortcut recorder's parsing, the conflict items and "Test this rule" through the real engine. Every view has a `#Preview` with fixture data. The XCUITest `RuleEditorUITests` opens the window from the menu, creates a rule, changes its fingers, gesture and action, and reads the result from `config.json` (CI only; it needs UI automation).
- **G2** Zone drawing tool ([07 §4](07-ui-ux.md#4-zones-screen)) ✅ (in review)

  **As built (G2).** A **Zones** section in the editor window (⌘2): the zone list with + Add and Presets ▾, a big static trackpad canvas (`TrackpadCanvas`, the device's aspect ratio, optional 10% grid) to draw, move, resize (8 handles) and nudge zones (arrow keys 1%, ⇧ 5%) with snapping to a 5% grid and other zones' edges, and an inspector (name, color, x/y/w/h in %, Used by N rules →, Reset Preset, Delete with reassignment). The rule editor's numeric zone popover became a small canvas of the rule's zone with the others dimmed; option-drag on it draws and assigns a new zone, and Edit Zones… jumps to the Zones section. The coordinate conversion, hit-testing and drag math are in `RuleEditing` (`ZoneGeometry`), and zone edits (`ZoneEdits`) use the in-place editing of G1, extended for zones ([06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1)). Deviations are in the **As built (G2)** notes of [07](07-ui-ux.md): no live fingers, color swatches instead of a free picker, one Snap toggle, no animated gesture preview.

  **Verification.** Swift Testing covers the conversion (y-flip, round trips, aspect ratio), hit-testing, the create/move/resize/snap/clamp/nudge math, every zone edit (byte-for-byte writes, rename propagation through names and name-derived IDs, delete with reassign or refuse, validation, undo and redo, external edits), and the engine: a rule recognizes in its zone's new rectangle and not the old one, both through `RuleTester` and in a running `MagicTouchRuntime` that shares the editor's store (live reload). Every new view has a `#Preview`. The XCUITest `testZonesScreenAddsAZoneThatARuleCanUse` opens Zones, adds a zone, sets its rectangle and name with the numeric fields, tries a drag on the canvas, and uses the zone in a new rule, reading the results from `config.json` (CI only).
- **G3** Onboarding wizard, full Settings screens, full menus, the Profiles screen, and the Gesture Cheat Sheet ([07](07-ui-ux.md))

## Backlog (not scheduled)
- Drawn-shape gestures (letters and circles) using a $1/$P recognizer
- Magic Mouse support (MultitouchSupport exposes it too)
- Per-display and per-Space profiles
- Non-rectangular zones
- External display brightness over DDC
- Plugin actions (a scriptable action bundle API)
- iCloud Drive sync of the config file
