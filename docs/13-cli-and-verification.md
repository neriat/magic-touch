# 13 — CLI (`mtctl`) & Verification

`mtctl` is the v1.0 power-user tool and the way coding agents prove that features work. It builds a [`MagicTouchRuntime`](02-architecture.md#3-composition-root-magictouchruntime) with the options each command needs. The pipeline from frames to engine to dispatcher is therefore the **same code** the app runs. Only the frame source and the flags differ.

## 1. Principles

- **Same code path as the app.** `mtctl` must not reimplement recognition or actions. If behavior differs between `mtctl` and the app, that is a bug.
- **Dry run by default.** Commands that could run actions (`simulate`, `replay`, `listen`) only print what *would* happen unless `--execute` is passed.
- **Scriptable.** Every command supports `--json`, which prints one JSON object per line. Exit codes are meaningful (§4).
- **Works alongside the app.** `mtctl` never writes the config, except for `mtctl init`. It can run while the app is running. To avoid double actions, `--execute` refuses to run a live session (`listen --execute`) while the app is enabled, unless `--force` is given.

## 2. Commands

### `mtctl validate [path]`
- Loads the config (by default the app's `config.json`).
- Checks it against the JSON Schema, then runs `ConfigValidator` ([06 §3](06-data-model.md#3-validation)) and `ConflictAnalyzer` ([04 §9](04-gesture-engine.md#9-static-conflict-analysis-used-by-the-editor)). The conflict check is available from M4.
- Prints errors and warnings with the rule name and JSON path:
  ```
  ✘ rules[3] "Launch Foo": action.bundleID "com.foo.Bar" — no app with this bundle ID is installed
  ⚠ rules[0] "Middle Click": duplicates built-in "Look up (tap with three fingers)". Turn it off in System Settings ▸ Trackpad ▸ Point & Click
  ✔ 11 rules valid, 1 error, 1 warning
  ```

### `mtctl init [--force]`
Writes the Starter Pack config to the default location. Without `--force`, it refuses if a config already exists.

### `mtctl run-action '<action json>'` · `mtctl run-action --rule "<name>"`
- Runs one action immediately through the real `ActionDispatcher`, then prints the `ActionResult`.
- Examples:
  - `mtctl run-action '{"type":"mouseClick","button":"middle"}'`
  - `mtctl run-action '{"type":"systemKey","key":"volumeUp"}'`
  - `mtctl run-action --rule "Launch Terminal"`
- `--delay 2s` waits before running, so you have time to move the cursor somewhere useful.

### `mtctl simulate "<gesture>" [options]`
Builds synthetic frames with the `TouchScript` DSL, runs them through the real engine with the given config, and prints every engine output. With `--execute`, it also runs the actions.

The gesture description is a short phrase:

| Phrase | Meaning |
|---|---|
| `3-finger tap` | 3 fingers down at the pad center, then lifted after 80 ms with no movement |
| `2-finger double-tap` | Two 2-finger taps 150 ms apart |
| `1-finger long-press` | Held 700 ms |
| `4-finger swipe up` (also `down`, `left`, `right`, `up-left`…) | Moves 30% in 200 ms |
| `2-finger edge-swipe from right going left` | Starts within the edge band |
| `2-finger slide up 25%` | Continuous: moves 25% over 400 ms |
| `2-finger pinch out` / `pinch in` | Spread changes ±40% |
| `2-finger rotate cw 45` | Rotates 45° |
| `tip-tap right` | One finger rests, and a second finger taps to its right |

Options:
- `--at x,y` sets the start centroid (normalized, origin bottom-left).
- `--zone "<name>"` starts inside the center of that zone.
- `--config <path>` uses a different config.
- `--frontmost <bundleID>` pretends that app is frontmost, for testing per-app profiles.
- `--jitter 0.003` adds noise.
- `--stagger 30ms` lands the fingers one after another.
- `--execute` runs the actions. `--json` prints JSON output.

Output example (the format as implemented: session lines, failures, claims, recognitions with their time from the first touch, the action, the session end and the rules that were not candidates):
```
$ mtctl simulate "2-finger swipe up" --zone "Left Edge" --config scripts/e2e-config.json
simulating "2-finger swipe up" in Left Edge at (0.10, 0.50), 31 frames, config …/scripts/e2e-config.json — dry run
session 1 began
  ⚑ Launch Terminal    claimed the session
  ✔ Launch Terminal    RECOGNIZED at 117ms
→ action openApp(com.apple.Terminal)  [dry run — use --execute to run]
session 1 ended: 2 finger(s), 242 ms, started in Left Edge
  ✕ Middle Click       not a candidate: fingers 2 ≠ 3
  ✕ Volume Up          not a candidate: zone: started outside Bottom Edge
  …
✔ 1 rule fired (dry run)
```
With `--json`, each of these is one JSON object per line (`simulate`, `sessionBegan`, `failed`, `recognized`, `action`, `sessionEnded`, `summary`); the `action` object carries `rule`, `action`, `result`, `ok`, `dryRun`, `details` and `output`.

### `mtctl replay <file.mtrec> [--execute] [--speed 1.0] [--config path]`

`--speed 0` replays as fast as possible; the engine runs on a manual clock either way, so the result does not depend on the speed.
Feeds a recording through the engine and prints the outputs, in the same format as `simulate`. It is used for bug reports and for fixtures ([08 §6](08-playground.md#6-recording-format)).

### `mtctl listen [--execute] [--force] [--raw] [--duration 10] [--config path]`
- Runs the live trackpad through the engine and prints sessions and outcomes as they happen. This is the v1.0 answer to "why didn't my gesture fire?".
- `--raw` also prints frames, like `dump`.

### `mtctl doctor [--json] [--quick] [--fix] [--export path.zip]`
Prints a status report. Each line has a ✔/⚠/✘ status and a fix hint:
- macOS version, app version, and whether the Magic Touch app is running and enabled
- MultitouchSupport load and layout check, and the devices with their fps over a 2-second sample
- permissions:
  - Accessibility, for the app **and** for the current terminal (posting events from `mtctl` needs it)
  - Input Monitoring
- config path, validity and rule count, and the log path
- Secure Input state
- event tap state and suppression leak counter (from M4; read from the running app over its status file, §5)
- built-in gesture conflicts ([09 §4](09-system-integration.md#4-coexisting-with-built-in-gestures))

`--quick` skips the 2-second fps sample. The exit code is 4 when the terminal lacks Accessibility, 1 when any other line is ✘, else 0.

`--fix` (also `make grant`) walks through the Accessibility grant as far as macOS allows ([09 §1.2](09-system-integration.md#12-stable-signing-for-development-important)): it shows the terminal's own prompt if the terminal lacks the grant; launches the app with `--request-accessibility` (or sends the running app `magictouch://request-accessibility`) so the app shows its system prompt and appears in the list; opens System Settings ▸ Privacy & Security ▸ Accessibility; reveals `Magic Touch.app` in Finder for dragging into the list; then polls the app's status file until it reports the grant (`--timeout`, default 3 minutes) and prints "✔ Accessibility granted". `--app PATH` picks the bundle (default: the running app, then the Debug build in the current checkout, then Launch Services). It never edits the TCC database or clicks in System Settings.

`--export` writes the diagnostics bundle described in [09 §10](09-system-integration.md#10-privacy) (arrives in M5).

### `mtctl watch-events [--for 5s] [--all] [--swallow] [--json]`
- Installs a session-level event tap and prints the events that Magic Touch posts, identified by the `MagicTouchMarker` in `eventSourceUserData`, one per line, such as `otherMouseDown button=2 click=1 [MTCH] swallowed` or `keyDown keyCode=13 flags=cmd [MTCH]`. It prints a `# watching …` line once the tap is live.
- `--all` prints every mouse, keyboard, scroll and system-defined event.
- `--swallow` makes the tap **drop** the marked events after printing them: they are observed but never reach an app. `scripts/e2e.sh` uses it so a test middle click or ⌘W never lands in the user's windows. Only marked events are dropped; the user's own input passes through.
- Used as an effect probe: it proves a click or key action really reached the system event stream. The tap needs Accessibility for the terminal (exit code 4 otherwise).

### `mtctl probe window|frontmost|running|quit`
Small effect probes for `scripts/e2e.sh` that need no Automation permission (they use the Accessibility API and `NSRunningApplication` instead of System Events):
- `probe window [--app BUNDLE_ID]` prints the focused window's frame and whether it matches the left half, right half or maximized frame of its screen, as JSON.
- `probe frontmost` prints the frontmost app's bundle ID; `probe running BUNDLE_ID` exits 0 when it runs.
- `probe quit BUNDLE_ID [--force]` asks the app to quit and waits 5 s; `--force` then terminates it (only for apps the script launched).

### `mtctl dump [--device N] [--json] [--record out.mtrec] [--duration 10]`
The M1 `mtdump` tool, moved here unchanged ([03 §6](03-touch-input.md#6-mtdump-cli-package-executable)).

## 3. Effect probes

Acceptance criteria use these probes to show that an action had a real effect. Each one is a single command, so agents can run it.

| Action | Probe | Pass condition |
|---|---|---|
| Volume up/down (`systemKey`, `adjust volume`) | `osascript -e 'output volume of (get volume settings)'` before and after | The value changed in the expected direction (start from 50%) |
| Mute | `osascript -e 'output muted of (get volume settings)'` | Toggled |
| Mouse click (any button) | `mtctl watch-events --swallow` running while the action runs | It prints the down/up pair with the right button number (and the click never lands) |
| Keyboard shortcut | `mtctl watch-events --swallow` | It prints keyDown/keyUp with the key code and flags |
| Open app | `pgrep -x <ProcessName>` | Exit code 0 after the action (start with the app quit) |
| Open URL or file | `lsappinfo front` / `pgrep` of the handler app | The handler app is running or frontmost |
| Shell action | A command that writes a marker file, such as `touch /tmp/mt-e2e-<uuid>` | The file exists |
| AppleScript action | A script that writes a marker file | The file exists |
| Window management | `mtctl probe window --app <bundleID>` (Accessibility; System Events would need an Automation grant) | `leftHalf`/`rightHalf`/`maximize` is `true` |
| Mission Control, App Exposé, Show Desktop | The action result of `simulate --execute --json` names the Dock notification it sent (`details: ["Dock notification com.apple.expose.awake"]`); a Dock notification is not an input event, so watch-events cannot see it. With the fallback, watch-events shows the posted key | Notification sent. The visual result is a manual check |
| Next/previous Space | `mtctl watch-events` shows ⌃→ / ⌃← | Event posted. The visual result is a manual check |
| Brightness | `mtctl watch-events` shows the system-defined event | Event posted. The brightness value can't be read reliably |
| Suppression (M4) | `mtctl doctor --json`, field `suppression.leaked` from the running app's status file | Unchanged after the simulated claimed session |

## 4. Exit codes

| Code | Meaning |
|---|---|
| 0 | Success. For `simulate` and `replay`, at least one rule fired |
| 1 | Command error (bad arguments, file not found) |
| 2 | Config invalid (`validate`), or loading failed |
| 3 | `simulate`/`replay`: no rule fired |
| 4 | Missing permission needed for `--execute` or `watch-events` |
| 5 | Touch input unavailable (`listen`, `dump`) |

## 5. App status file

The running app writes `~/Library/Application Support/MagicTouch/status.json` at most once per second, and only when something changed. It holds the enabled/paused state, permissions, devices, issues, the event tap state, suppression counters and the last 20 triggers. `mtctl doctor` reads it. `mtctl` never sends commands to the app; it only reads this file. Users can toggle or pause the app through the URL scheme ([09 §9](09-system-integration.md#9-single-instance-and-url-scheme)).

## 6. End-to-end script (`scripts/e2e.sh`)

This is the agent-run acceptance suite. Each case does four things:
1. Sets up the starting state, for example volume 50% or Terminal quit.
2. Runs `mtctl simulate "<gesture>" --config scripts/e2e-config.json --execute --json`.
3. Runs the effect probe.
4. Prints `PASS`/`FAIL` with details.

The script exits non-zero if any case fails. It restores the original state at the end (volume and mute, quit apps it launched, delete marker files).

It is safe to run while someone works on the same Mac:
- Clicks and keystrokes are posted while `mtctl watch-events --swallow` runs, so they are observed and dropped before any app sees them. Before each such case, the script posts a harmless F18 canary and waits until the probe reports it, so a probe that is not live yet can never let ⌘W through.
- Dock commands (Mission Control, App Exposé) cannot be swallowed: each runs once and is closed again by sending the same notification. Space switching runs next, then previous.
- Markers live in a per-run folder under `/tmp` (`MT_E2E_DIR`, passed to shell and AppleScript actions through the environment) that is deleted at the end. Terminal and TextEdit are quit only if they were not running before; the TextEdit test window is a document the script creates.
- `listen --execute` is never used.

- It runs **locally** on a Mac where the terminal has Accessibility permission. Run `mtctl doctor` first; the script stops with a clear message if permissions are missing.
- It does **not** run in CI. CI runners have no trackpad, and posting system events there is unreliable. CI runs `mtctl simulate` and `mtctl replay` in dry-run mode against fixtures instead ([11](11-testing-quality.md)).
- Each milestone from M3 onward adds its cases. The PR must include the script output.

M3 cases (`scripts/e2e-config.json`):
```
middle-click        3-finger tap                  → watch-events: otherMouseDown/Up button=2
mission-control     4-finger swipe up             → watch-events: Dock notification / key posted
next-space          4-finger swipe left           → watch-events: ⌃→
launch-terminal     2-finger swipe up @Left Edge  → pgrep -x Terminal
close-tab           3-finger swipe down @Top Edge → watch-events: ⌘W
shell-marker        1-finger long-press @Top Left → /tmp/mt-e2e-<id> exists
volume-up-key       2-finger double-tap @Bottom   → output volume increased
```
The script as implemented also runs `app-expose` (4-finger swipe down), `previous-space` (4-finger swipe right), `applescript-marker` (2-finger long-press @Top Left), `left-half` (3-finger swipe left @Right Edge on a TextEdit window, checked with `mtctl probe window`) and a negative `no-fire` case (a moving 3-finger "tap" fires nothing; exit code 3).

## 7. Permissions note

macOS attributes events posted by `mtctl` to the app that launched it: Terminal, iTerm, VS Code or Claude Code's host app. That app needs Accessibility permission once. `mtctl doctor` detects this and prints the exact fix:

> ✘ Accessibility not granted to "Terminal" — `mtctl --execute` can't post events. Open System Settings ▸ Privacy & Security ▸ Accessibility and enable Terminal.

The Magic Touch app needs its own Accessibility grant. Granting the terminal does not grant the app. `mtctl doctor --fix` (`make grant`) helps with both (§2).

## 8. Implementation notes (M3)

- `mtctl` is a thin executable; the commands live in the `MTCtlCore` library (testable). Arguments are parsed by hand (no third-party parser): `--name value` and `--name=value`.
- Commands that post events wait until 500 ms after the last post before exiting; macOS drops media-key events of a process that exits right away.
- AppleScript actions run on the main thread in `mtctl` (`Services.live(commandLine: true)`), see [05 §6](05-actions.md#6-implementation-notes-m3).
- `simulate --device builtIn16|builtIn14|magicTrackpad` picks the device aspect ratio (default: a 16-inch built-in trackpad). Phrases may write `2 fingers`, `double tap`, `long press`, `upleft`; `edge-swipe from <edge>` defaults to moving away from the edge. Pinch, rotate and tip-tap phrases are rejected until M4.
- `doctor` also reports the Dock bridge, the Space shortcuts (symbolic hotkeys 79/81), the app's signature (warning for ad hoc) and the app's issues from the status file.
