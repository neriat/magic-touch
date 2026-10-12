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

Output example:
```
$ mtctl simulate "2-finger swipe up" --zone "Left Edge"
session 1  fingers=2 (settled after 60ms)  start-zone=Left Edge
  ✕ Middle Click        not a candidate: fingers 2 ≠ 3
  ✕ Volume Strip        failed: wrongDirection(swipe, expected slide)   [M4+]
  ✔ Launch Terminal     RECOGNIZED at 92ms (moved 12.4%)
→ action openApp(com.apple.Terminal)  [dry run — use --execute to run]
```

### `mtctl replay <file.mtrec> [--execute] [--speed 1.0] [--config path]`
Feeds a recording through the engine and prints the outputs, in the same format as `simulate`. It is used for bug reports and for fixtures ([08 §6](08-playground.md#6-recording-format)).

### `mtctl listen [--execute] [--force] [--raw]`
- Runs the live trackpad through the engine and prints sessions and outcomes as they happen. This is the v1.0 answer to "why didn't my gesture fire?".
- `--raw` also prints frames, like `dump`.

### `mtctl doctor [--export path.zip] [--json]`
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

`--export` writes the diagnostics bundle described in [09 §10](09-system-integration.md#10-privacy).

### `mtctl watch-events [--for 5s] [--all]`
- Installs a listen-only event tap and prints the events that Magic Touch posts, identified by the `MagicTouchMarker` in `eventSourceUserData`.
- `--all` prints every mouse, keyboard, scroll and system-defined event.
- Used as an effect probe: it proves a click or key action really reached the system event stream.

### `mtctl dump [--device N] [--json] [--record out.mtrec] [--duration 10]`
The M1 `mtdump` tool, moved here unchanged ([03 §6](03-touch-input.md#6-mtdump-cli-package-executable)).

## 3. Effect probes

Acceptance criteria use these probes to show that an action had a real effect. Each one is a single command, so agents can run it.

| Action | Probe | Pass condition |
|---|---|---|
| Volume up/down (`systemKey`, `adjust volume`) | `osascript -e 'output volume of (get volume settings)'` before and after | The value changed in the expected direction (start from 50%) |
| Mute | `osascript -e 'output muted of (get volume settings)'` | Toggled |
| Mouse click (any button) | `mtctl watch-events --for 3s` running while the action runs | It prints the down/up pair with the right button number |
| Keyboard shortcut | `mtctl watch-events` | It prints keyDown/keyUp with the key code and flags |
| Open app | `pgrep -x <ProcessName>` | Exit code 0 after the action (start with the app quit) |
| Open URL or file | `lsappinfo front` / `pgrep` of the handler app | The handler app is running or frontmost |
| Shell action | A command that writes a marker file, such as `touch /tmp/mt-e2e-<uuid>` | The file exists |
| AppleScript action | A script that writes a marker file | The file exists |
| Window management | `osascript` reading the front window's bounds through System Events | The bounds match the expected half or maximized frame |
| Mission Control, App Exposé, Show Desktop | `mtctl watch-events` shows the posted key or Dock notification, plus a best-effort AX check of the Dock's state | Event posted. The visual result is a manual check |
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

The script exits non-zero if any case fails. It restores the original state at the end (volume, quit apps it launched, delete marker files).

- It runs **locally** on a Mac where the terminal has Accessibility permission. Run `mtctl doctor` first; the script stops with a clear message if permissions are missing.
- It does **not** run in CI. CI runners have no trackpad, and posting system events there is unreliable. CI runs `mtctl simulate` and `mtctl replay` in dry-run mode against fixtures instead ([11](11-testing-quality.md)).
- Each milestone from M3 onward adds its cases. The PR must include the script output.

Example case list (M3):
```
middle-click        3-finger tap                  → watch-events: otherMouseDown/Up button=2
mission-control     4-finger swipe up             → watch-events: Dock notification / key posted
next-space          4-finger swipe left           → watch-events: ⌃→
launch-terminal     2-finger swipe up @Left Edge  → pgrep -x Terminal
close-tab           3-finger swipe down @Top Edge → watch-events: ⌘W
shell-marker        1-finger long-press @Top Left → /tmp/mt-e2e-<id> exists
volume-up-key       2-finger double-tap @Bottom   → output volume increased
```

## 7. Permissions note

macOS attributes events posted by `mtctl` to the app that launched it: Terminal, iTerm, VS Code or Claude Code's host app. That app needs Accessibility permission once. `mtctl doctor` detects this and prints the exact fix:

> ✘ Accessibility not granted to "Terminal" — `mtctl --execute` can't post events. Open System Settings ▸ Privacy & Security ▸ Accessibility and enable Terminal.

The Magic Touch app needs its own Accessibility grant. Granting the terminal does not grant the app.
