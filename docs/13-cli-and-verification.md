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
| `2-finger pinch out` / `pinch in` | Fingers 15% apart; the spread changes ±40% over 300 ms |
| `2-finger rotate cw 45` | Fingers 15% apart turn 45° (default 45) over 300 ms |
| `tip-tap right` | One finger rests 150 ms, then a second finger taps 80 ms to its right (`3-finger tip-tap left`: two rest) |

Options:
- `--at x,y` sets the start centroid (normalized, origin bottom-left).
- `--zone "<name>"` starts inside the center of that zone.
- `--config <path>` uses a different config.
- `--frontmost <bundleID>` pretends that app is frontmost, for testing per-app profiles.
- `--jitter 0.003` adds noise.
- `--stagger 30ms` lands the fingers one after another.
- `--hold 500ms` rests the fingers this long after landing, before they move (M4).
- `--via-app` (Debug app only, M4) plays the gesture through the running app instead (§9).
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
Feeds a recording through the engine and prints the outputs, in the same format as `simulate`. It is used for bug reports and for fixtures (§10).

### `mtctl listen [--execute] [--force] [--raw] [--duration 10] [--config path]`
- Runs the live trackpad through the engine and prints sessions and outcomes as they happen. This is the v1.0 answer to "why didn't my gesture fire?".
- `--raw` also prints frames, like `dump`.
- From M7 it also installs a listen-only tap on left and right mouse down/up, so physical presses reach the engine and click gestures can be tried live (§12). Without the terminal's Accessibility grant it prints a warning and runs without presses.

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

`--export <path.zip|folder> [--include-scripts] [--log-hours 2]` (M5) writes the diagnostics bundle described in [09 §10](09-system-integration.md#10-privacy) and [09 §12](09-system-integration.md#12-implementation-notes-m5).

### `mtctl watch-events [--for 5s] [--all] [--swallow] [--json]`
- Installs a session-level event tap and prints the events that Magic Touch posts, identified by the `MagicTouchMarker` in `eventSourceUserData`, one per line, such as `otherMouseDown button=2 click=1 [MTCH] swallowed` or `keyDown keyCode=13 flags=cmd [MTCH]`. It prints a `# watching …` line once the tap is live.
- `--all` prints every mouse, keyboard, scroll and system-defined event.
- `--swallow` makes the tap **drop** the marked events after printing them: they are observed but never reach an app. `scripts/e2e.sh` uses it so a test middle click or ⌘W never lands in the user's windows. Only marked events are dropped; the user's own input passes through.
- Used as an effect probe: it proves a click or key action really reached the system event stream. The tap needs Accessibility for the terminal (exit code 4 otherwise).

### `mtctl probe window|frontmost|running|quit|scroll|click`
Small effect probes for `scripts/e2e.sh` that need no Automation permission (they use the Accessibility API and `NSRunningApplication` instead of System Events):
- `probe window [--app BUNDLE_ID]` prints the focused window's frame and whether it matches the left half, right half or maximized frame of its screen, as JSON.
- `probe frontmost` prints the frontmost app's bundle ID; `probe running BUNDLE_ID` exits 0 when it runs.
- `probe quit BUNDLE_ID [--force]` asks the app to quit and waits 5 s; `--force` then terminates it (only for apps the script launched).
- `probe scroll [--count 5] [--dy 1] [--interval 50ms]` (M4) posts tiny pixel scroll events that carry the **test marker** `MagicTouchTestMarker` (`0x4D545445`, "MTTE"), not Magic Touch's own marker, so the app's event tap treats them like the user's input. Run it only while `watch-events --swallow` is live: the watcher reports test-marked events with `[TEST]` and drops them too.
- `probe click [--button left|right] [--hold 80ms]` (M7) posts one down/up pair with the test marker at the current pointer position, so the app's event tap treats it like the user's press. The same rule applies: run it only under `watch-events --swallow`.

### `mtctl dump [--device N] [--json] [--record out.mtrec] [--duration 10]`
The M1 `mtdump` tool, moved here unchanged ([03 §6](03-touch-input.md#6-mtctl-dump-formerly-mtdump)). `--record` writes a `.mtrec` file (§10). Like `listen` and `doctor`, it only registers and unregisters frame callbacks and never stops a device ([03 §5.1](03-touch-input.md#51-never-stop-a-shared-device-101)). DEBUG builds accept `--legacy-stop`, a DANGEROUS repro of the pre-1.0.1 `MTDeviceStop` bug.

### `mtctl bench [--rules 50] [--frames 20000] [--json]` (M6)
Times the hot paths against the budgets of [11 §6](11-testing-quality.md#6-performance-budgets-enforced-by-tests-where-possible) and prints p50, p99 and max per path; exit 1 if a p99 is over budget. `engine`: `GestureEngine.measureProcessing(_:)` times each `process(frame)` on the engine's own queue (no actor hop), with the Starter Pack plus generated rules up to `--rules` (every gesture family, 1–5 fingers, a third in zones) over a round robin of simulated gestures. `mtCallback`: `MTTouchConverter.convert` under a lock plus `FrameHub.receive` with one subscriber, 3 contacts per frame. `eventTap`: `EventSuppressor`'s callback body (`runCallbackBody`, package access) on scroll, momentum and click events with the claim toggling every 64 events. Build mtctl with `-c release` (`make bench`) for numbers that match the app; a Debug build prints a note.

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
| Suppression (M4) | `mtctl simulate --via-app` holds a claim in the running app while `mtctl probe scroll` posts test scrolls under a swallowing `watch-events`; the app's status file (`suppression.scroll`, `suppression.leaked`) | The probe sees none of the scrolls during the claim and all after it; `suppression.scroll` grows by the number posted; `suppression.leaked` is unchanged (§9) |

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

The running app writes `~/Library/Application Support/MagicTouch/status.json` at most once per second, and only when something changed. It holds the enabled/paused state, permissions, devices, issues, the event tap state, suppression counters and the last 20 triggers. `mtctl doctor` reads it. From M6, `process.debugBuild` says whether the app is a Debug build (only Debug builds honor the `magictouch://debug/…` routes, so `simulate --via-app` fails fast against a Release app and `scripts/e2e.sh` reports its three `--via-app` cases as `SKIP`). `mtctl` never sends commands to the app; it only reads this file. Users can toggle or pause the app through the URL scheme ([09 §9](09-system-integration.md#9-single-instance-and-url-scheme)).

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

## 9. Implementation notes (M4)

- **Phrases.** Pinch, rotate and tip-tap phrases may leave out the count (it defaults to 2). Tip-tap counts include the resting fingers.
- **Simulate output.** Continuous gestures print `BEGAN`, one `↕ step +1` line per step (each followed by its action) and `ENDED`; the summary counts rules and steps (`✔ 1 rule fired, 6 steps`). JSON `recognized` objects carry `step` or `phase` (`began`/`ended`); the `summary` object adds `rules` and `steps`.
- **Validate** runs `ConflictAnalyzer` (docs/04 §12) against the current built-in gestures: `✘` errors (identical triggers, 1-finger Whole Pad rules) make the exit code 2; `⚠` warnings and `ℹ` notes do not. The summary adds `, N notes`. Example (`scripts/e2e-conflicts.json`, four-finger Mission Control on):
  ```
  ✘ rules[1] "Tap B": same trigger as "Tap A"; only one fires ("Tap A", by priority, then rule order)
  ⚠ rules[3] "Strip Slide": competes with "Strip Swipe" (slide vertical vs swipe up in overlapping zones); at runtime the more specific rule wins
  ℹ rules[4] "Corner Tap": waits up to the double-tap interval (300 ms by default) for a possible "Corner Double-Tap" before it fires
  ⚠ rules[6] "Four Up": duplicates built-in "Mission Control / App Exposé (four-finger swipe)". Turn it off in System Settings ▸ Trackpad ▸ More Gestures (Magic Touch can't suppress it; both would act)
  ⚠ rules[7] "Pad Swipe": a 2-finger swipe on the Whole Pad breaks two-finger scrolling everywhere; put it in a zone
  ✘ rules[8] "Pad Hold": a 1-finger longPress on the Whole Pad breaks normal pointing; put it in a zone
  ✘ 9 rules valid, 2 errors, 3 warnings, 1 note
  ```
- **Doctor** adds "Built-in gestures" (how many are on, and which can't be suppressed), one line per conflict warning or error, "Event tap" (`running (hid level)`, re-enable count; ✔ when running) and "Suppression" (swallowed by kind, leaked). `--json` adds `eventTap` and the full `suppression` breakdown.
- **Status file.** `eventTap` = `{state, reenabled, debugSimulation}`; `suppression` = `{leaked, swallowed, scroll, momentum, gestures, clicks}` (the breakdown is optional, so an older file still reads). The app rewrites the file when the counters change.
- **Debug simulation (Debug builds only).** The suppression case needs a claimed session *inside the running app*, without touching the trackpad or the user's rules. `mtctl simulate … --via-app` resolves the start point, then opens `magictouch://debug/simulate?gesture=…&at=x,y&hold=ms&device=…&config=/abs/path` (`DebugSimulationRequest`, in `TouchScript`) without activating the app. The Debug app plays the frames in real time through a **second** `MagicTouchRuntime` (manual source, dry run, the given config) whose engine publishes its claim into `MagicTouchRuntime.debugClaim`, which the event tap ORs with the live engine's claim. Progress goes to the status file (`eventTap.debugSimulation`: `running` → `claimed` → `finished: N event(s) (…)`), which `mtctl` follows. Release builds ignore `debug` URLs.
- **e2e M4 cases** (22 in total): `volume-strip-up`/`-down` (6 steps, 50 → 88 / 12), `pinch-in`/`-out`, `rotate-cw`/`-ccw` (their ⌘-shortcuts, swallowed), `tip-tap-left`/`-right` (buttons 3/4, swallowed), `conflicts` (`validate scripts/e2e-conflicts.json` shows every §9 scenario; the built-in one only when four-finger Mission Control is on) and `suppression`: with a swallowing probe live, a Volume Strip session held 2.5 s is played through the app (`--via-app`); once the status file says `claimed`, five 1-pixel test scrolls are posted — the probe must see none of them and the app's `suppression.scroll` counter must grow by ≥ 5 — then, after the claim cleared, five more must reach the probe; `suppression.leaked` must not change. Every test scroll is dropped by the probe, so none reaches an app. The case needs the Debug app running (`make run`).

## 10. Recording format (`.mtrec`)

Recording captures raw frames, so engine bugs can be reproduced exactly and fixtures can be built.

`.mtrec` is gzip-compressed JSON Lines:

```
{"type":"header","version":1,"app":"0.1.0","os":"26.1","device":{"id":123,"builtIn":true,"sizeMM":[160,100]},"created":"2026-10-11T12:00:00Z","note":"3-finger tap misfire"}
{"type":"frame","t":1234.5678,"n":101,"touches":[{"id":3,"p":[0.81,0.42],"v":[0,1.2],"s":0.9,"a":1.57,"ma":12.1,"mi":9.4,"ph":"moved"}]}
{"type":"context","t":1234.60,"frontmost":"com.apple.Safari"}
{"type":"button","t":1234.71,"phase":"down","button":"primary"}
...
{"type":"footer","frames":523,"duration":4.1}
```

- Frame lines may also carry `"d"` (the device ID, only when it differs from the header's device), and touches may carry `"mm"` (absolute position in mm, omitted when zero), so a round trip is lossless. Readers skip unknown line types and reject a newer `version`.
- `button` lines (M7) are physical presses and releases ([04 §14](04-gesture-engine.md#14-physical-clicks-m7)). `dump --record` writes them when it can install its listen-only mouse tap (the terminal needs Accessibility); `replay` feeds them to the engine with `process(_ button:)`. Older readers skip them, so `version` stays 1.
- **Recording:** `mtctl dump --record out.mtrec [--duration N]` writes every frame it prints. It stops after `--duration` seconds or on Ctrl-C.
- **Replay:** `mtctl replay out.mtrec` (§2) feeds a **separate engine instance**, built from the current config (or `--config`), with the clock driven by frame timestamps. It is a dry run unless `--execute` is given. `--speed` sets the pacing; the result does not depend on it.
- **Fixtures:** to turn a recording into a test, copy it into `Packages/MagicTouchKit/Tests/Fixtures` with a `.config.json` and an `.expected.json`, which lists the gesture events produced with that config (`UPDATE_FIXTURES=1 swift test` regenerates it). See [11](11-testing-quality.md).
- **Privacy:** recordings contain only touch geometry and bundle IDs. Say so when asking users to attach one to a bug report.

## 11. Implementation notes (M5)

- **Simulate** prints the frontmost app and the profiles it resolved (`frontmost com.apple.Safari, profiles: Safari, Default`; JSON `simulate` adds `frontmost`, `profiles` and `disabledBy`). `--via-app` passes `--frontmost` to the app (`&frontmost=` in the debug URL) and sends the URL to the running copy named in the status file (`process.bundlePath`), never to another installed copy. The app's debug simulation follows the app's switch, pause and suspensions, so a paused app fires nothing (`app: finished: 0 event(s)`, exit 3).
- **Doctor** adds the pause end ("paused until …") and suspensions to the app line, and: "Profiles" (the frontmost app and its active profiles, from the app or resolved from the config), "Launch at login" (on, waiting for approval, off, unavailable), "Ignore after typing" (window and keyboard tap state), "Tap to click" and "Device watchdog" (restarts). `--json` adds `app.pausedUntil`, `app.loginItem`, `app.frontmost`, `app.profiles`, `app.disabledBy` and `app.suspended`.
- **Doctor `--export`** writes `doctor.txt`, `doctor.json`, `system.txt`, `config.json` (scripts redacted), `status.json` (script output redacted), `magictouch.log`, `unified.log` and `README.txt` in one folder inside the zip; a folder argument gets `MagicTouch-Diagnostics-<date>.zip`. Example:
  ```
  $ mtctl doctor --quick --export ~/Desktop/MagicTouch-Diagnostics.zip
  ✔ Wrote /Users/me/Desktop/MagicTouch-Diagnostics.zip
    doctor.txt, doctor.json, system.txt, config.json, status.json, magictouch.log, unified.log, README.txt
    AppleScript and shell sources are redacted (--include-scripts keeps them)
  ```
- **Status file** (all optional, so older files still read): `frontmost`, `profiles` (`{active, disabledBy}`), `loginItem`, `suspended` (`sleeping`, `userSwitched`, `screenLocked`), `typing` (`{ignoreAfterMs, tap}`), `tapToClick` and `watchdog` (`{restarts}`).
- **e2e M5 cases** (27 in total; `scripts/e2e-config.json` gains the profiles "Safari" (`apps`) and "No Gestures" (`disableIn` `com.example.e2e-game`) and the rule "Safari Close Tab", the same trigger as "Close Tab"):
  - `safari-profile`: `simulate "3-finger swipe down" --zone "Top Edge" --frontmost com.apple.Safari` fires "Safari Close Tab"; "Close Tab" is "replaced by an app-specific rule".
  - `safari-profile-other`: the same with `--frontmost com.apple.TextEdit` fires "Close Tab"; "Safari Close Tab" is "profile Safari not active".
  - `disable-in-apps`: `simulate "3-finger tap" --frontmost com.example.e2e-game` fires nothing (exit 3; "gestures disabled in com.example.e2e-game").
  - `pause-url`: `open -g -a <running app> 'magictouch://pause?minutes=1'` → the status file shows `paused` and `pausedUntil`, and `simulate "3-finger tap" --via-app` fires nothing (exit 3); `magictouch://resume` → it fires again. The script restores the pause state (also from its exit trap).
  - `safari-via-app`: `--via-app --frontmost com.apple.Safari` fires "Safari Close Tab" inside the app.

## 12. Click gestures (M7)

Click gestures ([04 §14](04-gesture-engine.md#14-physical-clicks-m7)) are tested the same way as every other gesture. `simulate` feeds presses to the engine directly. A real swallowed press is checked separately with `probe click`.

- **Simulate phrases:** `3-finger click`, `2-finger double click`, `1-finger long click` (also `double-click`, `doubleclick`, `long-click`, `longclick`), with `--zone`, `--at` and `--frontmost` as usual. The fingers rest 50 ms, then a click holds the press 80 ms, a double click leaves 150 ms between the release and the second press with the fingers down, and a long click holds 600 ms (the default 500 ms plus 100 ms). `--press 900ms` sets the press time (click gestures only); `--hold` keeps its meaning, extra rest after landing, before the press. Output lines add `▼ PRESS with N finger(s)` and `▲ RELEASE after N ms`, and JSON adds `press` (`fingers`) and `release` (`heldMs`) objects.
- **Simulate via the app:** `simulate "3-finger click" --via-app --hold 2500ms` plays the gesture in the running Debug app. While the fingers rest, a click rule is armed (`clickArmed`) and `eventTap.debugSimulation` reports `armed`; a real press then is swallowed by the app's tap. The press of the script itself goes to the debug engine only. The debug claim is ORed into the tap's claim, as for scroll (§9). The debug URL carries `press=ms` for `--press`.
- **Doctor:** a "Click gestures" check (`id` `clickGestures`) when the config has enabled click rules: how many, and whether the app's event tap runs (the presses come from it; a warning when it doesn't). The conflict errors for 1-finger Whole Pad click rules appear with the other conflicts.
- **Status file:** `suppression.clicks` also counts swallowed presses and releases. `eventTap.debugSimulation` gains `armed`.
- **listen and dump:** both install a listen-only tap on left and right mouse down/up (`PressMonitor`) when the terminal has Accessibility; otherwise they print a note and run without presses. `dump` prints `t=… PRESS primary` / `RELEASE` lines (JSON: `{"type":"button",…}`), and `--record` writes them as `button` lines (§10).

M7 cases (`scripts/e2e-config.json` gains "Click Middle" (3-finger click → middle click), "Double Click Marker" (2-finger double click @Top-Right Corner → shell marker) and "Long Click Marker" (1-finger long click @Bottom-Left Corner → AppleScript marker)):
```
click-middle        3-finger click                      → watch-events: otherMouseDown/Up button=2
double-click-marker 2-finger double click @Top-Right    → $MT_E2E_DIR/double-click-marker exists
long-click-marker   1-finger long click @Bottom-Left    → $MT_E2E_DIR/long-click-marker exists
click-tap-split     3-finger tap                        → "Middle Click" fires; "Click Middle": notClicked
no-fire-click-held  3-finger click --press 700ms        → nothing fires (exit 3), "Click Middle": tooSlow
click-suppression   simulate --via-app "3-finger click" --hold 2500ms; once the status says armed,
                    probe click posts a test press → watch-events sees no [TEST] press, suppression.clicks +2
                    (press and release); a probe click after the session is seen with [TEST]
```
A click-drag (movement while pressed) is covered by the engine tests; the phrases have no drag.
