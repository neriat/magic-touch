---
title: mtctl reference
---

# `mtctl` reference

`mtctl` is Magic Touch's command-line tool. It loads the same config and runs the same gesture
engine and actions as the app, so you can check a config, see what a gesture would do, and
find out why a gesture did not fire, all from the terminal.

```
mtctl <command> [options]
```

Options take a value as `--name value` or `--name=value`. Durations accept `500ms`, `2s`,
`1.5` (seconds) or `1m`. Unless `--config PATH` is given, commands use the app's config,
`~/Library/Application Support/MagicTouch/config.json`.

Install it with `make install` from a checkout of the repository (it lands in
`~/.local/bin/mtctl`), or build it with `make mtctl`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | OK. For `simulate` and `replay`, at least one rule fired |
| 1 | Command error: bad arguments, file not found, or the action failed |
| 2 | The config is invalid or could not be loaded |
| 3 | `simulate` / `replay`: no rule fired |
| 4 | A permission is missing (Accessibility for the terminal, for `--execute`, `watch-events` and `doctor`) |
| 5 | Touch input is unavailable |

## validate

```
mtctl validate [path] [--config path] [--json]
```

Loads a config (default: the app's `config.json`), checks it against the JSON Schema and the
validator, and reports conflicts with the built-in macOS trackpad gestures. Each line names the
rule and the JSON path:

```
✘ rules[3] "Launch Foo": action.bundleID "com.foo.Bar" — no app with this bundle ID is installed
⚠ rules[0] "Middle Click": duplicates built-in "Look up (tap with three fingers)". Turn it off in System Settings ▸ Trackpad ▸ Point & Click
✔ 11 rules valid, 1 error, 1 warning
```

Exit code 2 when the config has errors.

## init

```
mtctl init [path] [--config path] [--force]
```

Writes the Starter Pack config. Without `--force` it refuses to overwrite an existing file.

## run-action

```
mtctl run-action '<action json>' [--delay 2s] [--json]
mtctl run-action --rule NAME [--config path] [--delay 2s] [--json]
```

Runs one action immediately through the real action dispatcher and prints the result.
`--delay` waits first, so you can move the cursor somewhere useful.

```sh
mtctl run-action '{"type":"mouseClick","button":"middle"}'
mtctl run-action '{"type":"systemKey","key":"volumeUp"}'
mtctl run-action --rule "Launch Terminal"
```

## simulate

```
mtctl simulate "<gesture>" [options]
```

Builds synthetic touch frames for a gesture, runs them through the engine with your config and
prints every engine decision: sessions, claims, recognitions, the action, and why each other
rule was not a candidate. It is a dry run unless you pass `--execute`.

| Phrase | Meaning |
|---|---|
| `3-finger tap` | fingers land at the pad center and lift after 80 ms |
| `2-finger double-tap` | two taps 150 ms apart |
| `1-finger long-press` | held 700 ms |
| `4-finger swipe up` (`down`, `left`, `right`, `up-left`, …) | moves 30% in 200 ms |
| `2-finger edge-swipe from right going left` | starts in the edge band |
| `2-finger slide up 25%` | continuous: moves 25% over 400 ms |
| `2-finger pinch in` / `pinch out` | the spread changes ±40% over 300 ms |
| `2-finger rotate cw 45` | turns 45° (default) over 300 ms |
| `tip-tap left` / `3-finger tip-tap right` | rest, then tap a finger beside the resting one(s) |
| `3-finger click` | rest 50 ms, press the pad for 80 ms, release |
| `2-finger double click` | two presses 150 ms apart, the fingers resting |
| `1-finger long click` | the pad pressed for 600 ms |

| Option | Does |
|---|---|
| `--at x,y` | start centroid, normalized (0…1, origin bottom-left) |
| `--zone NAME` | start at the center of this zone |
| `--config PATH` | use another config |
| `--frontmost BUNDLE_ID` | pretend this app is frontmost (per-app profiles) |
| `--jitter 0.003` | add noise to the positions |
| `--stagger 30ms` | land the fingers one after another |
| `--device builtIn16\|builtIn14\|magicTrackpad` | the trackpad's size |
| `--hold 500ms` | rest the fingers this long before they move |
| `--press 900ms` | click gestures: keep the pad pressed this long |
| `--execute` | run the actions (needs Accessibility for the terminal) |
| `--via-app` | Debug builds of the app only: play the gesture through the running app |
| `--json` | one JSON object per line |

```
$ mtctl simulate "2-finger swipe up" --zone "Left Edge"
simulating "2-finger swipe up" in Left Edge at (0.10, 0.50), 31 frames, config … — dry run
session 1 began
  ⚑ Launch Terminal    claimed the session
  ✔ Launch Terminal    RECOGNIZED at 117ms
→ action openApp(com.apple.Terminal)  [dry run — use --execute to run]
session 1 ended: 2 finger(s), 242 ms, started in Left Edge
  ✕ Middle Click       not a candidate: fingers 2 ≠ 3
✔ 1 rule fired (dry run)
```

## replay

```
mtctl replay <file.mtrec> [--execute] [--speed 1.0] [--config path] [--frontmost BUNDLE_ID] [--json]
```

Feeds a recording (made with `mtctl dump --record`) through the engine, with the same output as
`simulate`. `--speed 0` replays as fast as possible; the result does not depend on the speed.

## listen

```
mtctl listen [--execute] [--force] [--raw] [--duration 10] [--config path] [--json]
```

Runs the live trackpad through the engine and prints sessions and outcomes as they happen: the
quickest answer to "why didn't my gesture fire?". It is a dry run unless you pass `--execute`.
`--raw` also prints the frames. `--duration` stops after that many seconds. With `--execute`,
it refuses while the app is running and enabled (every action would run twice) unless you pass
`--force`.

## doctor

```
mtctl doctor [--json] [--quick] [--config path]
mtctl doctor --fix [--app PATH] [--timeout 3m]
mtctl doctor --export path.zip [--include-scripts] [--log-hours 2]
```

Prints a status report, one line per check, each with ✔, ⚠, ✘ or ℹ and a fix hint:

- macOS and app version; whether the app is running, enabled or paused
- the touch framework, the trackpads and their frame rate (`--quick` skips the 2-second sample)
- Accessibility for the app **and** for your terminal; Input Monitoring
- the config: path, validity and rule count; the log path
- Secure Input, the event tap and its suppression counters
- conflicts with built-in trackpad gestures, per-app profiles, Launch at Login, ignore after
  typing, tap to click and the device watchdog

Exit code 4 when the terminal lacks Accessibility, 1 when any line is ✘, else 0.

`--fix` walks through the Accessibility grant: it prompts for the terminal if needed, asks the
app to show its system prompt, opens System Settings ▸ Privacy & Security ▸ Accessibility,
reveals `Magic Touch.app` in Finder for dragging into the list, then waits (`--timeout`,
default 3 minutes) until the app reports the grant. `--app` picks the app bundle. It never edits
the permission database or clicks in System Settings.

`--export` writes a diagnostics bundle (a zip, or a folder) for bug reports: the doctor report,
the app's status file, the config, the activity log and the last `--log-hours` hours (default 2)
of the unified log. AppleScript and shell sources are redacted unless you pass
`--include-scripts`.

## watch-events

```
mtctl watch-events [--for 5s] [--all] [--swallow] [--json]
```

Prints the mouse and keyboard events Magic Touch posts (they carry a marker), one per line,
such as `otherMouseDown button=2 click=1 [MTCH]`. `--all` prints every mouse, keyboard, scroll
and system event. `--swallow` drops the marked events after printing them, so test clicks and
keys never reach an app. Needs Accessibility for the terminal.

## dump

```
mtctl dump [--list] [--device N] [--json] [--record out.mtrec] [--duration 10]
```

Streams raw touch frames from the trackpad. `--list` lists the devices, `--device` picks one,
and `--record` writes a `.mtrec` recording (gzip JSON Lines) to attach to bug reports or replay
later. It only listens: it never stops the trackpad, so the system's own gestures keep working.

## probe

```
mtctl probe window [--app BUNDLE_ID]
mtctl probe frontmost
mtctl probe running BUNDLE_ID
mtctl probe quit BUNDLE_ID [--force]
mtctl probe scroll [--count 5] [--dy 1] [--interval 50ms]
mtctl probe click [--button left|right] [--hold 80ms]
```

Small effect probes used by the repository's end-to-end script: the focused window's frame,
the frontmost app, whether an app runs, quitting an app, and posting test-marked scroll
events or one test-marked click at the pointer (run `scroll` and `click` only while
`watch-events --swallow` is live).

## bench

```
mtctl bench [--rules 50] [--frames 20000] [--json]
```

Times the hot paths against the performance budgets: the gesture engine's `process(frame)` with
50 rules (p99 < 200 µs), the MultitouchSupport callback (p99 < 50 µs) and the event tap callback
(p99 < 20 µs). Exits 1 when a budget is missed. Build mtctl in release mode for meaningful
numbers (`make bench`).

## version

```
mtctl version
```

Prints the version. `mtctl help` prints the usage.
