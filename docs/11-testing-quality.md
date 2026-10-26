# 11 — Testing & Quality

## 1. Test pyramid

| Layer | Framework | Runs in CI | What |
|---|---|---|---|
| Unit | **Swift Testing** (`@Test`, `#expect`) | ✅ | Models, validation, migrations, features math, each recognizer, arbiter, conflict analyzer, action → `SyntheticEvent` mapping |
| Scripted gesture tests | Swift Testing + `TouchScript` DSL | ✅ | End-to-end engine behavior from synthetic touches |
| Fixture replay | Swift Testing | ✅ | Real recorded `.mtrec` files → the expected `GestureEvent`s |
| CLI dry-run | `mtctl simulate` / `mtctl replay` / `mtctl validate` run as shell steps | ✅ | The whole runtime from config to engine to (dry-run) dispatcher, with exit codes checked |
| **End-to-end, agent-run** | `scripts/e2e.sh`: `mtctl simulate --execute` plus effect probes ([13 §6](13-cli-and-verification.md#6-end-to-end-script-scriptse2esh)) | ❌ (local only; needs Accessibility) | **Real actions really happen**: clicks posted, volume changed, apps launched, marker files written. Required in every PR from M3 on |
| UI smoke | XCUITest | ✅ | v1.0: the app launches as a menu-bar agent and the menu has its items. Phase 2: editor flows |
| Hardware | Swift Testing, tagged `.requiresHardware` | ❌ (local only) | Bridge loads, devices enumerate, frames arrive |
| Hands-on | Short per-milestone list in the PR, plus the release checklist (§5) | Each milestone and release | Real fingers on the real trackpad, as confirmation |

**The rule for v1.0:** a feature is done when it is proven by automated tests **and** by `scripts/e2e.sh` (for anything with a real-world effect). A milestone's acceptance must never depend only on a person looking at a screen.

## 2. `TouchScript` DSL

`TouchScript` is its own library target (not test-only), because `mtctl simulate` uses it to turn gesture phrases into frames ([13 §2](13-cli-and-verification.md#2-commands)). Tests generate frames at 120 Hz from a readable script:

```swift
let frames = TouchScript(device: .builtIn16)       // aspect + size presets
    .down(fingers: 2, at: (0.90, 0.30), spacing: 0.05)  // two fingers at x≈0.9
    .wait(0.05)
    .move(by: (0, 0.25), over: 0.30)               // slide up 25% in 300 ms
    .up()
    .frames()

let out = try await EngineHarness(config: .fixture("starter")).run(frames)
#expect(out.events.map(\.summary) == ["Volume Strip began", "Volume Strip step +1", …, "Volume Strip ended"])
#expect(out.events.filter(\.isStep).count == 6)    // 0.25 / 0.04 = 6 steps
#expect(out.claims.first?.suppressScroll == true)
```

Helpers:
- `.tap(fingers:at:duration:)`
- `.stagger(ms:)` (fingers land one after another)
- `.pinch(scale:over:)`
- `.rotate(degrees:over:)`
- `.jitter(amplitude:)` (adds noise)
- `.palm(at:)`
- `.press(button:)` and `.release()` (M7): a physical press and release at the current time, for click gestures ([04 §14](04-gesture-engine.md#14-physical-clicks-m7))
- `.click(fingers:at:hold:spacing:button:)` and `.doubleClick(fingers:at:hold:gap:spacing:)` (M7): fingers down, press, release, lift

Scripts with presses produce `[EngineInput]` (`.frame(TouchFrame)` or `.button(ButtonEvent)`, in time order) through `.inputs()`; `.buttonEvents()` lists the presses. `.frames()` still returns only the frames. `EngineHarness.run` takes frames, a script or inputs.

`EngineHarness` uses a `ManualClock`, ticks the engine between frames, and collects outputs.

## 3. Required engine test cases (minimum)

| Area | Cases |
|---|---|
| Settling | Fingers staggered 40 ms apart count as 3 (not 1, 2, 3). Staggered 120 ms apart counts as a count change, so the 2-finger candidate fails |
| Tap | Recognized within limits. Fails when duration > 200 ms. Fails when movement > 3%. 3-finger tap with uneven lift order |
| Double-tap | Recognized. The second tap too late gives a single tap. Single-tap deferral when a double-tap rule exists |
| Long-press | Recognized at 0.5 s. Movement cancels it. Repeat interval fires N times |
| Swipe | Each of the 4 directions. Wrong direction fails. 8-way diagonals. `onLift` cancel by moving back. Too slow fails |
| Edge-swipe | Starts outside the edge band, so it does not match |
| Slide | Step count is `floor(distance/step)`. Invert flips the sign. Cross-axis movement after begin is ignored. Leaving the zone with `.start` continues; with `.stay` it fails |
| Pinch/rotate | Thresholds. A swipe-like translation fails the pinch |
| Tip-tap | Left and right. The anchor moving fails it |
| Click (M7) | Recognized at release. Held > `clickMaxDuration` fails. Movement while pressed fails (click-drag). Fingers staying down after the release still fire. Count is taken at the press. A session with no press fails with `notClicked`. A down after the session ended (tap to click) is ignored. A press fails a tap candidate with `clicked` |
| Double-click (M7) | Two presses in one session. Two presses across two sessions. Second press too late gives a single click. Single-click deferral when a double-click rule exists |
| Long click (M7) | Recognized at 0.5 s while held. Early release fails it. Repeat interval fires N times while held |
| Zones | Start/stay/centroid modes. Boundaries are inclusive at the start and exclusive at the end. Whole Pad |
| Arbitration | Smaller zone wins. App profile beats global. Priority overrides. Require-to-fail ordering. Claimed session excludes others |
| Profiles | Include and exclude. Disable-in-apps. Shadowing an identical global trigger |
| Claims | Continuous claims early. Swipe claims at recognition. Claims clear 100 ms after the session ends. Tap sets `suppressClicks`. `clickArmed` is set only while a click candidate is possible for the current count, cleared at session end and when another rule claims; a press claims for the click rule |
| Robustness | Missing empty frame → session timeout. Device id interleaving. Palm excluded. Hover ignored. 11 contacts do not crash |
| Dry run | Events are marked `dryRun`. The dispatcher does not execute them |

## 4. Other tests

- **ConfigModel:** encode/decode round-trip for every enum case. Unknown types are preserved. Example configs validate against the JSON Schema, using a small validator in tests or a vendored JSON Schema library in the test target only.
- **ConfigStore:** atomic write, debounce, external-edit reload, migration v0→v1 (create a synthetic v0 to exercise the pipeline), the newer-version read-only path, the corrupted file → backup restore path.
- **ActionKit:**
  - The `RecordingEventPoster` asserts the exact `SyntheticEvent`s, for example: middle click is `otherMouseDown` with button 2 and then up; volume up is a system-defined event with subtype 8, key 0, and a down/up pair.
  - Script timeout kills the process.
  - Sequences honor the delay.
- **SuppressionPolicy (M7):** an unmarked left or right down with `clickArmed` is swallowed together with its up; marked downs pass; every unmarked left/right down and up is recorded in `ButtonActivityCell`.
- **ConflictAnalyzer:** a table of rule sets with system gesture states → the expected warnings.
- **Fixture replay:** for each `Fixtures/*.mtrec`, run it with `Fixtures/*.config.json` and compare against `*.expected.json`. Regenerate with `UPDATE_FIXTURES=1 swift test`.

## 5. Manual QA matrix (release checklist)

| Area | Checks |
|---|---|
| Devices | Apple silicon Macs only. Built-in trackpad (14" and 16" MacBook Pro, MacBook Air). Magic Trackpad (USB-C), connected over Bluetooth and over cable. Both at once. Hot-plug during use |
| OS states | Sleep/wake (lid close and open). Fast user switching. Screen lock. Full-screen apps. Stage Manager on. Multiple displays |
| Permissions | Fresh install onboarding. Revoke Accessibility while running, so issues appear and the tap stops gracefully. Re-grant |
| Conflicts | System 3-finger drag on, plus a 3-finger swipe rule → warning shown. Look-up tap on, plus the Middle Click rule → warning |
| Suppression | Volume Strip in Safari, Xcode and Finder: no page scroll while sliding in the strip (leak counter ≤ 1 event). Scrolling outside the strip is unaffected |
| Actions | Every action type at least once. Secure Input (focus a password field) → key actions skipped with a log entry |
| Performance | Activity Monitor: idle CPU ~0% (< 0.3%) with the window closed. While touching, < 3% on the slowest supported chip (M1). Memory < 80 MB |
| Updates | Sparkle update from the previous version → relaunch → config intact |
| Accessibility | VoiceOver on the editor. Keyboard-only rule creation. Reduce Motion and Reduce Transparency |

## 6. Performance budgets (enforced by tests where possible)

| Metric | Budget | How measured |
|---|---|---|
| MT callback time | p99 < 50 µs | Signposts (`OSSignposter`) in debug builds, and an Instruments template in the repo |
| Engine `process(frame)` | p99 < 200 µs with 50 rules | Swift Testing benchmark-style test using `ContinuousClock`. Fail if over 1 ms in CI |
| Gesture threshold to action posted | < 10 ms | Signpost interval |
| Event tap callback | p99 < 20 µs | Signposts |
| Idle wakeups | 0 timers while no session and the window is closed | Instruments Energy log, as a manual check |

**How it is measured (M6).** `mtctl bench` (docs/13 §2; `make bench` builds it in release mode) times the engine, the MultitouchSupport callback body and the event tap callback body with `ContinuousClock` and checks the p99 budgets; `BenchTests` keeps the engine under the 1 ms CI limit in the Debug test build. Idle cost is checked on the installed Release app with `top -l 2 -s 60 -stats cpu,idlew` (CPU and idle wakeups over 60 s without touches) and `footprint`. Signposts and an Instruments template were not added (deviation): the bench measures the same code paths without Instruments.

Release-build results at 1.0 (MacBook Pro, Apple silicon, macOS 27): engine `process(frame)` with 50 rules p50 8.5 µs / **p99 45.8 µs** (budget 200 µs); MT callback p99 **0.8 µs** (50 µs); event tap callback p99 **0.04 µs** (20 µs); installed app idle over 60 s: **0.0 % CPU (10 ms CPU time), 0 idle wakeups**, 18 MB footprint, 7 threads. Gesture threshold to action posted is not timed separately; the engine side of it is the `process(frame)` number above.

## 7. Definition of Done (every PR)

- Builds with zero warnings, and `swift test` passes.
- New engine behavior has a `TouchScript` test. A fixed bug has a regression test or fixture.
- User-visible strings are in the String Catalog.
- Docs are updated when behavior differs from this spec. **The spec is the source of truth. Change the spec first.**
