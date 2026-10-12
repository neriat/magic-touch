# 08 — Playground, Gesture Trainer & Recording

> **Scope note.** In v1.0 only **§6 (Recording format)** applies. `mtctl dump --record` writes recordings, `mtctl replay` plays them, and tests use them as fixtures. The live finger view built in M1 is kept as "Live View" in the menu bar, **frozen**: no zone overlays, panels or other new features. Everything else in this document is **Phase 2**. In v1.0, `mtctl listen` and the log file answer "why didn't my gesture fire?" ([13](13-cli-and-verification.md)).

The Playground is where users **see** what the trackpad and the engine are doing. It is also the main debugging tool for developers.

## 1. Layout

```
┌ Playground ──────────────────────────────────────────────────────────────────────┐
│ Device [Built-in Trackpad ▾]  [Dry Run ◉]  [● Rec]  [▶ Replay ▾]   120 fps · 0 drop│
├───────────────────────────────────────────────────────┬──────────────────────────┤
│  ┌──────────────────────────────────────────────────┐ │ NOW                      │
│  │ Left Edge │                          │ Right Edge│ │ Fingers: 2 (settled)     │
│  │           │                          │   ◯3 ⟶    │ │ Zone:  Right Edge        │
│  │           │                          │   ◯4 ⟶    │ │ Centroid Δ (0.00, 0.21)  │
│  │           │                          │  ┊trail   │ │ Spread 1.02× Rot +2°     │
│  │           │                          │           │ │ Claim: Volume Strip 🔒    │
│  └──────────────────────────────────────────────────┘ │──────────────────────────│
│   [Grid] [Trails] [Velocity] [Zones] [Hover] [IDs]     │ CANDIDATES               │
│                                                       │ ● Volume Strip  BEGAN ▮▮▮▮│
│  ┌ Event log ───────────────────────── [Clear][Copy] ┐│   step +5                 │
│  │ 12:01:03.412  ✅ Volume Strip  step +1  (dry run)  ││ ✕ Launch Terminal         │
│  │ 12:01:03.380  🔒 Claimed by Volume Strip           ││   wrong direction (↕ vs ↑)│
│  │ 12:01:02.950  ✕ Middle Click  moved 6% > 3%        ││ ✕ Middle Click            │
│  │ 12:01:02.700  ✅ Middle Click → middle click        ││   finger count 2 ≠ 3      │
│  └────────────────────────────────────────────────────┘│                          │
└───────────────────────────────────────────────────────┴──────────────────────────┘
```

## 2. Live mirror

- The mirror is a `TimelineView(.animation)` and a `Canvas`. Each frame it draws:
  - the pad
  - the zones (highlighted when occupied)
  - the fingers (ellipse, ID, color)
  - trails over 300 ms
  - velocity vectors
  - the centroid as a crosshair
  - the start centroid as a hollow crosshair
  - the translation vector between the two crosshairs
  - a spread circle when there are ≥ 2 fingers
- **Hover** contacts are drawn at 25% opacity when the Hover toggle is on.
- **Palm** contacts are drawn hatched in gray and labelled "palm".
- Toggles live on a glass toolbar under the canvas. They persist with `@AppStorage`.
- **Device picker:** "All devices" overlays every device, with a corner label. Otherwise one device is shown.
- **Header stats:** fps per device, dropped frames, and the event-tap state (`active`, `disabled`, or `re-enabled ×N`). Also a **leak counter**: the number of scroll events that passed through during a claimed session. It verifies suppression quality.
- **Performance:** the canvas reads `PlaygroundModel.latestSnapshot`, a lock-protected plain property and **not** an observed one. It reads this once per display frame. It never triggers SwiftUI diffing at 120 Hz.

## 3. Recognizer panel (right column)

- **NOW** section: the settled finger count, the zone(s) the session started in, the feature values (centroid Δ, spread ratio, rotation, duration) and the claim status.
- **CANDIDATES** section: one row per candidate rule in the current session, sorted by score. Each row shows:
  - the state chip: Possible (gray), Began (blue), Recognized (green), Failed (red)
  - a progress bar (`Recognizer.progress`)
  - the step counter for continuous gestures
  - the failure reason in plain words, using the `FailReason` description, for example "moved 6% (max 3%)"
- **NOT CANDIDATES** (collapsed): rules that were excluded at filtering time, and why. For example "zone: started outside Right Edge", "fingers 2 ≠ 3", or "profile Safari not active".
- This panel is the answer to US-21, "why didn't my gesture fire?".
- Rows stay visible for 3 s after the session ends, then fade, so the user can read them.

## 4. Gesture Trainer

The trainer is a focused mode for one rule. It opens from the rule editor ("Test this rule") or from the sidebar ("Trainer").

```
┌ Trainer: Volume Strip ────────────────────────────────────────────┐
│  Do: 2 fingers · slide up/down · start in Right Edge               │
│  ┌──────────── canvas with ghost animation + live fingers ───────┐ │
│  └────────────────────────────────────────────────────────────────┘ │
│  Attempts 10   ✅ 8   ✕ 2     Success 80%                          │
│  Misses: started outside zone (1) · fingers settled as 3 (1)       │
│  Suggestions: Zone looks tight — widen Right Edge to 25%? [Apply]  │
│  Threshold: slideStep [====|-----] 0.04   [Apply to rule]          │
│  [Reset stats]                     [Done]   [Go Live ✓]            │
└────────────────────────────────────────────────────────────────────┘
```

- The trainer always runs in dry run for the rule under test. Other rules are muted (not executed) while the trainer is open.
- **What counts as an attempt:** each session in which this rule was a candidate, or would have been one apart from the zone or finger count. Those cases count as misses with a reason.
- **Suggestions** come from simple heuristics over the misses:
  - If more than 30% of the misses have `tooShort` with values within 20% of the threshold, suggest lowering the threshold.
  - If starts outside the zone are within 5% of the zone border, suggest widening the zone.
  - If the finger count is off by one, suggest checking palm rejection.
- **Live threshold sliders** for the rule's gesture update the trainer's compiled rule immediately. "Apply to rule" persists the values.

## 5. Dry run

- A **global** dry run is a toolbar toggle that also appears in the menu bar menu. A **per-rule** dry run is a rule flag.
- In dry run:
  - Recognition and suppression still happen.
  - The action is not executed.
  - The log shows "(dry run)".
  - The HUD shows a dashed outline and a "TEST" tag, if HUD dry-run display is on.
- **While the Playground window is key, global dry run is ON by default.** A setting controls this ("Playground runs actions"). Users can test gestures without triggering actions in the Playground itself, for example a click.

## 6. Recording format

Recording captures raw frames, so engine bugs can be reproduced exactly and fixtures can be built.

`.mtrec` is gzip-compressed JSON Lines:

```
{"type":"header","version":1,"app":"0.1.0","os":"26.1","device":{"id":123,"builtIn":true,"sizeMM":[160,100]},"created":"2026-10-11T12:00:00Z","note":"3-finger tap misfire"}
{"type":"frame","t":1234.5678,"n":101,"touches":[{"id":3,"p":[0.81,0.42],"v":[0,1.2],"s":0.9,"a":1.57,"ma":12.1,"mi":9.4,"ph":"moved"}]}
{"type":"context","t":1234.60,"frontmost":"com.apple.Safari"}
...
{"type":"footer","frames":523,"duration":4.1}
```

- Frame lines may also carry `"d"` (the device ID, only when it differs from the header's device), and touches may carry `"mm"` (absolute position in mm, omitted when zero), so a round trip is lossless. Readers skip unknown line types and reject a newer `version`.
- **Recording:** use ⌘R, or the ● Rec button. The recording stops with ⇧⌘R or after 60 s. Recordings save to `Recordings/` with an auto name and an optional note.
- **Replay** (the ▶ menu): choose a recording and a speed (0.25×, 0.5×, 1×, 2×).
  - Replay feeds a **separate engine instance**, built from the current config, with the clock driven by frame timestamps. Replay is always dry run.
  - The mirror and panels show the replayed data, with a "REPLAY" watermark and a scrubber timeline.
- **Export:** "Export Recording…" writes the `.mtrec` file. "Save as Test Fixture…" writes the recording and an `expected.json`, which lists the gesture events produced with the current config, to a chosen folder. Developers copy these into `Tests/Fixtures`. See [11](11-testing-quality.md).
- **Privacy:** recordings contain only touch geometry and bundle IDs. The UI states this when the user exports a recording.

## 7. Event log

- An in-memory ring of 500 entries. Each entry has a timestamp, an icon, the rule, a message and its kind (fired, step, claimed, failed, action error, system: device connected, tap re-enabled, and so on).
- Filters: All, Fired, Failures, System. Each entry has a "Copy" item, and there is a "Copy all as text" button for bug reports.
- Clicking a rule name selects that rule in the Rules section.
