# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Click gestures (M7).** Rules can now trigger on a physical click of the trackpad, the same way taps work: `"gesture": "click"`, `"doubleClick"` and `{"type": "longClick", "repeatIntervalMs": 150}`, with a finger count and an optional zone (a 3-finger click → middle click, a double click in a corner, a long click that repeats). When a click rule matches the fingers and zone, the system's own click is swallowed and the rule fires on the release; a click-drag fires nothing. New thresholds `clickMaxDuration`, `clickMaxMovement`, `doubleClickInterval` and `longClickDuration`. A physical click now cancels tap rules for that touch. `mtctl simulate "3-finger click"` (with `--press`), `mtctl probe click`, presses in `listen`, `dump --record` and `replay`, a "Click gestures" doctor check, and a Clicks family in the rule editor. Click rules need the app's event tap (Accessibility).
- **App icon and menu-bar hand.** Magic Touch has its own icon: a pointing hand with two tap arcs, in light, dark and tinted variants (`AppIcon.icon`). The menu bar uses the same hand instead of SF Symbols: an outline while idle, filled with the arcs for half a second when a gesture fires, and dimmed while paused. Every other hand in the app (sidebar, HUD, onboarding, gesture icons, trackpads) is now the app's own drawing too, as custom symbols that scale with text.

### Fixed
- **Release workflow.** A retried asset upload no longer fails the release ("already exists"): the release is created once, assets are uploaded with `--clobber` and retried, then checked. Re-running the job for a tag updates its release.

### Changed
- Tag releases now attach `mtctl-X.Y.Z-arm64.tar.gz` and lead the notes with the install steps for the unsigned build, so publishing the draft is the only manual step.
- `.sha256` files use the `shasum -c` format (`<hash>  <file>`).

## [1.1.0] - 2026-10-12

### Changed
- **No duplicate HUD.** Rules whose action already makes macOS show its own HUD (volume, mute, brightness, keyboard backlight — such as the Volume Strip) no longer also show the Magic Touch toast. Set `"feedback": {"hud": true}` on a rule to bring it back.

### Fixed
- Per-rule `feedback` overrides (`hud`, `haptic`, `sound`) are now honored; they were parsed but ignored.

### Added
- **G1 — Rule list and rule editor.** **Edit Rules… (⌘,)** in the menu opens the Magic Touch
  window (the app shows in the Dock while it is open): profiles in the sidebar; the rules list
  with switches, trigger chips such as `2·↕ Right Edge`, action labels, conflict, invalid,
  dry-run and fired-just-now badges, search, multi-select, a context menu (Duplicate, Test,
  Enable/Disable, Move to Profile, Delete), drag to reorder or to move to another profile, and
  Add Starter Pack when there are no rules; and the rule editor: name (generated until you type
  one), fingers, zone with a numeric zone editor and zone mode, every gesture with its
  parameters, every action type (shortcut recorder, app and Shortcuts pickers, AppleScript and
  shell editors with Run Now, sequences), feedback, thresholds with Reset to global, priority,
  cooldown, conflicts with fixes, **Test This Rule** (plays the gesture through the engine in
  dry run and says whether it would fire, or why not), Run Action Now and Go Live. ⌘N adds a
  rule in dry run. Undo and redo work for every edit.
- `ConfigStore.saveEdit` and the `RuleEditing` package target: GUI edits change only the rule
  they touch in `config.json`, keep names, `keys` strings, `$schema`, unknown keys and your
  formatting, add no IDs, back up the file first and are refused (not written) when they would
  make a rule invalid. Hand edits made while the window is open show up live (docs/06 §1.2).
- **G2 — Zone drawing tool.** A **Zones** section in the editor window (⌘2): the zone list
  (presets marked, custom zones, **+ Add**, **Presets ▾**), a big trackpad canvas at your
  trackpad's aspect ratio where you drag to draw a zone, drag to move it, use 8 handles to
  resize it and arrow keys to nudge it (1%, ⇧ 5%), with snapping to a 5% grid and to other
  zones' edges (toggleable) and an optional grid; and an inspector with name, color, x/y/width/
  height in percent, **Used by N rules →**, **Reset Preset** and **Delete** (which lists the
  rules that use the zone and moves them to Whole Pad or another zone). The rule editor shows a
  small canvas of the rule's zone with the others dimmed; **option-drag** on it draws a new zone
  for the rule, and **Edit Zones…** opens the Zones section. **File ▸ New Zone (⇧⌘N).** Zone
  edits are saved in place like rule edits: renaming a zone updates the rules that name it,
  invalid zones (under 5% × 5%, off the pad, duplicate or preset names) are refused, and undo
  works.
- **G5 — Onboarding, Settings, Profiles, menus and the Gesture Cheat Sheet (Phase 2 complete).**
  - **Welcome window** on first launch (and Help ▸ Show Onboarding): Accessibility (it notices the
    grant by itself), optional Input Monitoring, the built-in trackpad gestures that collide with
    the Starter Pack, a Starter Pack checklist with those rules unchecked, and "Try a 3-finger tap".
  - **Profiles** (⌘3): turn profiles on and off, see which apply to the app in front ("Active
    now"), edit the name and the scope (Global with exceptions, Only in these apps, No gestures in
    these apps) and its apps (from running and installed apps, or by bundle ID), and delete a
    profile while choosing where its rules go. Renaming updates the rules that name it.
  - **Settings** (⌘4, ⌘,): Launch at Login, menu bar and Dock icons, a global on/off shortcut,
    update checks; the HUD, haptics and sound; every gesture threshold as a slider with a typed
    value and help, palm rejection, ignore-after-typing and Reset All to Defaults; trackpads (turn
    one off for Magic Touch); the built-in gestures with conflicts marked; log level, config
    folder, Export Diagnostics… and Reset Magic Touch… (with a backup).
  - **Permissions** (⌘5): Accessibility, Input Monitoring and Automation with their state, why
    they are needed, Open System Settings and Re-check.
  - **Import and export** `.magictouch` files (File menu, drag and drop, or open in Finder): the
    import shows every script it would run before it can be confirmed, merges matching zones and
    profiles, and renames what clashes.
  - **Menus:** File (New Rule/Zone/Profile, Import/Export), View (⌘1–⌘5), Gestures (Enable ⌘E, Dry
    Run ⇧⌘D, Test Selected Rule ⌘T, Enable/Disable ⌥⌘E, Go Live, Add Starter Pack), Help (docs,
    Gesture Cheat Sheet, Release Notes, Report an Issue…, Open Logs, Show Onboarding). The status
    menu adds Profiles ▸, Settings… and a Permissions shortcut.
  - **Gesture Cheat Sheet:** every enabled rule by profile with a mini trackpad, the gesture, its
    chip and the action; copy as text or print.
- `settings.disabledDeviceIDs` and `settings.logLevel` now take effect (a turned-off trackpad is
  ignored without being stopped; the level filters `magictouch.log`).

### Changed
- The app may now rewrite `config.json` when you save an edit in the rule editor; before G1 it
  never rewrote a file you edited (docs/06 §1).
- First launch opens the welcome window instead of the system Accessibility prompt and the "Magic
  Touch is running" notification. **⌘,** now opens Settings; Edit Rules… stays in the menu bar menu.

## [1.0.1] - 2026-10-12

### Fixed
- **A trackpad could lose all system gestures** (Mission Control, Spaces, pinch zoom…) while
  pointing and scrolling kept working, until a restart. Magic Touch, `mtctl` and the tests called
  `MTDeviceStop` on the shared trackpad whenever they stopped listening (quit, sleep, hot-plug,
  watchdog, the end of every `mtctl dump`/`listen`/`doctor` run). Now nothing ever stops a device:
  stopping listening only unregisters the frame callback, `MTDeviceStart` runs at most once per
  device per process, the device object is held for the life of the process, and sleep/wake,
  screen unlock, user switching, hot-plug and the watchdog re-register callbacks instead of
  stopping and starting devices (docs/03 §5.1). If a trackpad already lost its gestures, restart
  the Mac (or sleep and wake it).

### Added
- `mtctl doctor` explains the symptom and the cure ("System trackpad gestures").
- `mtctl dump --legacy-stop` (Debug builds only, DANGEROUS): reproduces the old start/stop
  behaviour to confirm the root cause deliberately.

## [1.0.0] - 2026-10-12

The first release: a headless menu-bar agent driven by `config.json` and checked with `mtctl`.

### Added
- **M6 — Release pipeline & 1.0.** Sparkle 2 updates ("Check for Updates…", daily automatic
  checks, no system profiling; the EdDSA public key comes from the `MT_SPARKLE_PUBLIC_KEY` build
  setting). Release scripts: `scripts/release.sh` (archive, Developer ID export, codesign and
  `lipo -archs` checks), `scripts/make-dmg.sh`, `scripts/notarize.sh`, `scripts/update-cask.sh`,
  `scripts/bump-version.sh`; `make release`, `make dmg` (an unsigned DMG without Developer ID)
  and `make install` (Release build signed with the Magic Touch Dev identity, installed to
  `/Applications`, `mtctl` to `~/.local/bin`, then `mtctl doctor --quick`). `release.yml` runs
  on `v*` tags (signing, notarization, GitHub Release, appcast, Homebrew cask; each step that
  needs a missing secret is skipped with a notice) and has an unsigned dry-run job;
  `pages.yml` publishes the user docs (getting started, a config reference generated from the
  schema, the `mtctl` reference, an FAQ), the appcast and `schema/v1.json`. The Homebrew cask
  template is `Casks/magic-touch.rb`. `mtctl bench` times the hot paths against the
  performance budgets. The status file reports `process.debugBuild`, and `scripts/e2e.sh`
  skips its `--via-app` cases against a Release app.
- **M5 — Profiles & system robustness.** Per-app profiles are reported everywhere: the status
  file (`frontmost`, `profiles`), `mtctl simulate` (`frontmost …, profiles: …`), `mtctl doctor`
  and a `STATE` log line when the active set changes; `simulate --via-app --frontmost` drives
  them inside the app. The URL scheme is complete: `magictouch://toggle`, `pause?minutes=N`,
  `resume` and `reload` (debug routes stay Debug-only), and the app is single-instance. Pause
  shows "Paused until …" in the menu and `pausedUntil` in the status file and doctor. Launch at
  Login handles `requiresApproval` (menu item to System Settings ▸ Login Items, status file,
  doctor). Sleep/wake, fast user switching and screen lock suspend and reset the engine (wake
  re-checks the event tap); device changes are logged; the device watchdog now runs, fed by the
  event tap's trackpad activity. Ignore-after-typing runs a listen-only keyboard tap (Input
  Monitoring) when `ignoreAfterTypingMs` > 0. Click suppression follows the system tap-to-click
  setting. `mtctl doctor --export` writes a diagnostics zip (scripts redacted unless
  `--include-scripts`). e2e: 27 cases (Safari-only rule, disable-in-apps, pause URL, profiles
  via the app).
- **M4 — Zones, continuous gestures & scroll suppression.** New recognizers: slide (continuous
  steps, invert, acceleration, early claims in zones), pinch and rotate (discrete or continuous,
  never waiting on each other) and tip-tap (left/right, repeatable); zone modes start, stay and
  centroid. `adjust` and `stepped` run per continuous step, with an `ENDED` summary line, a
  volume level HUD (CoreAudio) and rate-limited haptics. The app runs `EventSuppressor`, a
  HID-level event tap on its own thread that swallows scroll (including momentum), gesture
  events and tap-to-click pairs of claimed sessions, re-enables itself and counts swallowed and
  leaked events (status file, `mtctl doctor`). `SystemGestureReader` reads every built-in
  trackpad gesture and `ConflictAnalyzer` reports the docs/04 §9 conflicts in `mtctl validate`,
  `mtctl doctor`, the log and the Starter Pack (Volume Strip, Brightness Strip and Back/Forward
  now run). `mtctl simulate` gains pinch, rotate and tip-tap phrases, `--hold` and (Debug app)
  `--via-app`; `mtctl probe scroll` and test-marked events in `watch-events` support the new
  e2e suppression case. `scripts/e2e.sh` now has 22 cases.

### Removed
- The Playground and the Live View: the "Live View…" menu item (⇧⌘L), its window and the
  `MagicTouchUI` package target (`TrackpadCanvas`, `PlaygroundView`/`PlaygroundModel`). The
  Playground and the Gesture Trainer are dropped from the product, Phase 2 included; the `.mtrec`
  format moved from docs/08 (deleted) to docs/13 §10. Recording (`mtctl dump --record`), `listen`
  and `replay` are unchanged.

### Fixed
- Launch at Login no longer reads "unavailable (the system can't find this copy of the app)"
  for an installed app that was never registered: `SMAppService` reports `.notFound` for that,
  which now means "off". "Unavailable" is kept for copies on a read-only volume (the DMG) or
  App Translocation copies, and each state has its own `mtctl doctor` hint.
- `make build` and `make test-ui` regenerate the Xcode project first (`xcodegen generate
  --use-cache`), so a checkout whose generated project predates new `App/` files builds.
- Two config backups written in the same millisecond no longer overwrite each other.
- **M3 — It works end to end.** Real gestures run real actions, driven by `config.json`.
  `ConfigStore` loads the hand-editable format (optional IDs, zones and profiles by name,
  presets, `"keys": "cmd+shift+t"`, short forms), validates it with rule paths, keeps the last
  valid config on a bad edit, reloads live within ~200 ms (including rename-and-replace saves),
  keeps backups and has a migration scaffold; the Starter Pack is written on first launch, and
  `Schema/magictouch-config.schema.json` plus `config.example.jsonc` document the format.
  `ActionKit` runs every action of docs/05 (mouse, keys, media keys, system commands through
  the Dock bridge with fallbacks, open app/URL/file, Shortcuts, AppleScript, shell, windows,
  sequences, none) with permission, Secure Input and cooldown checks. `MagicTouchRuntime`
  composes config, touch input, engine, actions, permissions, the activity log
  (`~/Library/Logs/MagicTouch/magictouch.log`) and `status.json`. The app is a thin wrapper with
  the v1.0 menu bar, icon states, HUD, haptics and the first-launch flow. `mtctl` replaces
  `mtdump`: `validate`, `init`, `run-action`, `simulate`, `replay`, `listen`, `doctor`
  (`--fix`), `watch-events` (`--swallow`), `dump` and e2e probes. `make dev-cert` creates a
  stable local signing identity, `make grant` walks through the Accessibility grant, and
  `make e2e` runs `scripts/e2e.sh`.
- Demo: `make dev-cert && make grant`, then tap with three fingers (middle click) and watch
  `tail -f ~/Library/Logs/MagicTouch/magictouch.log`. From the terminal:
  `mtctl simulate "3-finger tap" --config scripts/e2e-config.json`.
- **M2 — Gesture engine: core.** `ConfigModel` defines every config type (zones and presets,
  profiles, rules, triggers, all gestures and actions, settings, thresholds with per-rule
  overrides) with discriminated-union JSON that keeps unknown types intact. `GestureEngine` is
  an actor on its own queue with sessions, finger-count settling, palm rejection, the
  candidate filter (profiles, fingers, start/stay/centroid zones), the tap, double-tap,
  long-press (with repeat), swipe (4- and 8-way) and edge-swipe recognizers, the
  require-to-fail arbiter with tap/double-tap deferral, an atomic `ClaimState` and dry run.
  `EngineTestSupport` adds the `TouchScript` DSL and `EngineHarness`. The app runs the engine
  on live frames with a hard-coded test rule set and logs every result.
- Demo: `make run`, then
  `log stream --level info --predicate 'subsystem == "com.magictouch.app" AND category == "engine"'`
  and tap the trackpad with three fingers.
- **M1 — Touch input & raw visualizer.** `MTSBridge` loads the private MultitouchSupport
  framework with `dlopen`/`dlsym`, checks the `MTTouch` layout (static asserts plus a runtime
  sanity check) and turns raw contacts into `TouchFrame`s with phases. `TouchCore` adds the
  touch types, `FrameRingBuffer`, `FrameHub`, `DeviceManager` (hot-plug with debounce,
  sleep/wake restart, watchdog), the `.mtrec` recording format (gzip JSON Lines) and
  `FakeTouchSource`. `SystemIntegration` watches IOKit hot-plug and sleep/wake. The
  Playground shows a live trackpad mirror (fingers with IDs, 300 ms trails, velocity arrows,
  grid, device picker, fps and dropped-frames header). New CLI: `mtdump`.
- Demo: `make dump` (or `swift run --package-path Packages/MagicTouchKit mtdump --duration 10`),
  then touch the trackpad. In the app, open Playground and touch the trackpad.
- **M0 — Scaffold & CI.** XcodeGen project (`project.yml`), the `MagicTouchKit` Swift package
  with placeholder targets for every module, a placeholder `mtdump` CLI, Swift Testing smoke
  tests, an XCUITest smoke test, Makefile, lint configs, and the GitHub Actions CI workflow.
- App shell: a menu-bar extra with "Open Magic Touch…" and "Quit Magic Touch", and a main
  window whose sidebar lists Rules, Zones, Profiles, Playground, Trainer, Settings,
  Permissions and About as placeholders.
- Demo: `make run`, click the hand icon in the menu bar, choose "Open Magic Touch…".
