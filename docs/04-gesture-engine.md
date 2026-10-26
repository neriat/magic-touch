# 04 — Gesture Engine

`GestureEngine` is pure Swift. It has no AppKit and is deterministic. Given a sequence of `TouchFrame`s and `ButtonEvent`s (physical clicks, §14), a `RuleSet` and an `EngineContext` (frontmost app, enabled flags, clock), it produces `EngineOutput`s. Every behavior in this document must be covered by tests ([11](11-testing-quality.md)).

## 1. Pipeline per frame

```
TouchFrame
   │
   ▼
SessionTracker ── opens/updates/closes Session (per device)
   │                   └─ computes SessionFeatures (incremental)
   ▼
CandidateFilter ── on session open / finger-count change: select rules whose
   │                 scope, fingerCount, zone and device match → active recognizers
   ▼
Recognizers ── each candidate's state machine advances with new features
   │
   ▼
Arbiter ── resolves conflicts, grants claims, emits GestureEvents
   │
   ▼
ClaimState (atomic)  +  EngineOutput stream
```

## 2. Sessions

A **session** starts when a device goes from 0 to ≥1 touching (non-hovering) contacts. It ends when the device returns to 0. The engine also forces a session to end if no frame arrives for 250 ms, which protects against a missed empty frame.

```swift
struct Session {
    let id: UUID
    let deviceID: UInt64
    let startTime: TimeInterval
    var contacts: [Int32: ContactTrack]   // by touch id
    var fingerCount: Int                   // current settled count (see §3)
    var maxFingerCount: Int
    var countHistory: [(t: TimeInterval, count: Int)]
    var features: SessionFeatures
    var claimedBy: Rule.ID?
    var ignored: IgnoreReason?             // palm, typing, disabled
}

struct ContactTrack {
    let id: Int32
    let startTime: TimeInterval
    let startPosition: SIMD2<Float>
    var position: SIMD2<Float>
    var velocity: SIMD2<Float>
    var pathLength: Float
    var maxSize: Float
    var endTime: TimeInterval?
    var isPalm: Bool
}
```

### SessionFeatures (updated every frame, O(fingers))

| Feature | Definition |
|---|---|
| `centroid`, `startCentroid` | Mean position of the active contacts. The centroid is re-based whenever the finger count changes, so a finger landing does not cause a jump. |
| `translation` | `centroid - startCentroid`, accumulated across re-bases. |
| `duration` | `now - startTime` |
| `spread`, `startSpread` | Mean distance of the contacts from the centroid. Used for pinch. |
| `rotation` | Accumulated angle change of the vectors from the centroid to each contact, averaged over contacts and unwrapped. Used for rotate. |
| `maxDisplacement` | The largest displacement of any contact from its start position. Used for tap and long-press "stillness". |
| `startZoneHits` | For each zone, whether **all** contacts that were present at settle time started inside it. |
| `currentZoneHits` | For each zone, whether all current contacts are inside it. |
| `centroidZoneHits` | For each zone, whether the current centroid is inside it. |

## 3. Finger counting (settling)

Fingers rarely land at exactly the same time. The engine therefore uses a **settle window**:
- When the contact count changes, start a timer of `settleTime` (default **60 ms**).
- The **settled count** is the count that holds for the entire window. The settled count also updates immediately if all contacts lift. This handles very fast taps: for a tap, the count is the **maximum simultaneous count** observed in the session.
- Candidate selection runs again every time the settled count changes. When the count changes, recognizers that were selected for the old count **fail** with the reason `fingerCountChanged`. The exception is recognizers that declare `allowsAddingFingers`. None do in v1.
- **Palm rejection:**
  - A contact counts as a palm if `size > palmSizeThreshold` (default 1.6) or `majorAxis > palmAxisThreshold`. Palms are excluded from the finger count.
  - A contact that starts within `edgeIgnoreMargin` (default 0, configurable up to 5%) of the bottom edge on built-in pads is also excluded. This covers thumbs resting near the edge.

## 4. Candidate filtering

A rule is a **candidate** for a session if all of the following hold:
1. The global switch is on, the app is not paused, the rule is enabled, and its profile is enabled.
2. The profile scope matches the frontmost app (§8).
3. `trigger.fingers == session.fingerCount`, using the settled count. Tap-family gestures compare against `maxFingerCount` at lift instead. Click-family gestures (click, double-click, long click) compare against the count of counted contacts at the moment of the press (§14).
4. The device matches. In v1 every rule applies to any device.
5. The zone matches according to `trigger.zoneMode`:
   - `.start`: all contacts started inside the zone. This is the default. A slide that leaves the zone continues.
   - `.stay`: all contacts are inside the zone for the entire session. Leaving the zone fails the recognizer with `leftZone`.
   - `.centroid`: the centroid is inside the zone at session start. This is useful for small zones with many fingers.
   - `zone == nil` means the Whole Pad.
6. The session is not `ignored`. Sessions are ignored during the post-typing window when the "ignore after typing" setting is on.

## 5. Recognizers

Each gesture type has its own recognizer, which is a value-type state machine:

```swift
protocol Recognizer {
    var ruleID: Rule.ID { get }
    var state: RecognizerState { get }    // .possible, .began, .changed, .recognized, .ended, .failed(Reason)
    var progress: Double { get }          // 0…1 toward recognition (for snapshots)
    var claimsEarly: Bool { get }         // request suppression before recognition (slides in edge zones)
    mutating func update(_ s: Session, now: TimeInterval) -> [RecognizerSignal]
    mutating func sessionEnded(_ s: Session, now: TimeInterval) -> [RecognizerSignal]
}
enum RecognizerSignal { case recognized, began, step(Int), ended, failed(FailReason) }
```

`FailReason` is a human-readable enum. It is shown by `mtctl simulate`, `replay` and `listen`, and written to the activity log. Its cases are:
- `tooSlow(actual, limit)`
- `tooShort(actual, needed)`
- `movedTooMuch(actual, limit)`
- `wrongDirection(actual, expected)`
- `fingerCountChanged(from, to)`
- `leftZone`
- `lostToHigherPriority(ruleID)`
- `interruptedByLift`
- `notClicked`: the session ended without a press, so a click-family candidate had nothing to recognize (§14)
- `clicked`: a press happened during the session, which fails tap-family candidates (§14)

### 5.1 Default thresholds (`Thresholds`)

Every value can be set globally in Settings ▸ Gestures and overridden per rule. Distances are in normalized short-axis units ([03 §4](03-touch-input.md#4-coordinate-system)).

| Key | Default | Used by |
|---|---|---|
| `settleTime` | 0.060 s | all |
| `tapMaxDuration` | 0.200 s | tap, double-tap, tip-tap |
| `tapMaxMovement` | 0.030 | tap, double-tap, long-press, tip-tap (anchor) |
| `doubleTapInterval` | 0.300 s | double-tap |
| `longPressDuration` | 0.500 s | long-press |
| `swipeMinDistance` | 0.120 | swipe, edge-swipe |
| `swipeMaxDuration` | 0.800 s | swipe |
| `swipeDirectionRatio` | 2.0 (dominant axis ≥ 2× the other axis; for 8-way, an angle tolerance of ±22.5°) | swipe |
| `swipeFireMode` | `.onThreshold` (alternative: `.onLift`) | swipe |
| `slideActivation` | 0.020 | slide |
| `slideStep` | 0.040 per step | slide |
| `slideAcceleration` | off. When on, the step size shrinks as velocity rises (factor 1.0 down to 0.5) | slide |
| `pinchMinScale` | 0.25 (25% spread change) | pinch |
| `rotateMinAngle` | 20° | rotate |
| `edgeWidth` | 0.050 | edge-swipe (start region) |
| `clickMaxDuration` | 0.500 s (press to release) | click, double-click |
| `clickMaxMovement` | 0.030 (while pressed) | click, double-click, long click |
| `doubleClickInterval` | 0.350 s (first release to second press) | double-click |
| `longClickDuration` | 0.500 s | long click |
| `palmSizeThreshold` | 1.6 | counting |
| `ignoreAfterTyping` | 0.0 s (off). The typical value is 0.3 s | candidate filter |

### 5.2 Recognizer state machines

**Tap (`count: 1`)**
- `.possible` starts at session start.
- The recognizer fails if `maxDisplacement > tapMaxMovement`, or if `duration > tapMaxDuration` while any contact is still down.
- At session end, if `maxFingerCount == fingers` and all contacts lifted within `tapMaxDuration`, the tap is **recognized**.
- If a double-tap rule with the same fingers, zone and scope exists, the tap is **deferred** (see §6.3).

**Double-tap**
- The recognizer needs two tap sessions within `doubleTapInterval`, with the same fingers. The second tap's centroid must be within 0.1 of the first tap's centroid.
- It is the only recognizer that spans two sessions. The engine keeps a `pendingTap` record between sessions.

**Long-press**
- `.possible` starts at session start.
- The recognizer fails if the contacts move more than `tapMaxMovement`.
- It is **recognized** at `duration ≥ longPressDuration` while all the fingers are still down. It fires once.
- Optional `repeatInterval` (for example 0.15 s): after recognition, the gesture keeps firing while the fingers are held.

**Swipe (direction ∈ up/down/left/right, plus diagonals if `directions == .eight`)**
- Track `translation` (the centroid displacement).
- The swipe is recognized once `|translation| ≥ swipeMinDistance` within `swipeMaxDuration`, and the direction test passes:
  - **4-way:** dominant axis ≥ `ratio` × the minor axis. The sign gives the direction.
  - **8-way:** `atan2(translation)` is compared against the 8 sector centers ±22.5°.
- If the direction is wrong, the recognizer fails with `wrongDirection`.
- With `fireMode .onThreshold`, the swipe fires as soon as the threshold is crossed. With `.onLift`, it fires when the session ends, if the swipe is still valid. `.onLift` lets the user cancel by moving back.

**Edge-swipe (edge ∈ left/right/top/bottom, direction inward or along the edge)**
- At session start, every contact must lie within `edgeWidth` of the chosen edge.
- After that, the gesture is recognized with the same rules as a swipe in the configured direction.
- Edge-swipe ignores the `zone` field.

**Slide (continuous; axis ∈ vertical/horizontal; `invert: Bool`)**
- The slide **begins** when the movement along the axis exceeds `slideActivation` and the axis is dominant (ratio ≥ 1.5).
  - When it begins, the slide emits `.began` and sets `claimsEarly`.
  - Slides in a zone claim the session as soon as the fingers settle in the zone. This means system scrolling never starts.
- After that, the slide accumulates movement along the axis. Each time the accumulator passes ±`slideStep`, it emits `.step(±1)` and subtracts the step. The sign is: up or right = +1, unless `invert` is set.
- Movement along the other axis is ignored after the slide has begun.
- At session end, the slide emits `.ended`.

**Pinch (in/out)**
- The ratio `spread / startSpread` is computed only while `fingers ≥ 2`.
- **Out** is recognized when the ratio is ≥ `1 + pinchMinScale`. **In** is recognized when the ratio is ≤ `1 − pinchMinScale`.
- If the translation exceeds `swipeMinDistance` before the pinch is recognized, the pinch fails. This avoids confusing a swipe with a pinch.
- Optional `continuous: true` mode emits steps every `pinchMinScale/2`. This is intended for zoom.

**Rotate (cw/ccw)**
- The gesture is recognized when `|rotation| ≥ rotateMinAngle` with the matching sign. The convention is that **positive means counter-clockwise** in pad coordinates.
- Optional continuous mode emits a step every `rotateMinAngle/2`.

**Tip-tap (side ∈ left/right; `fingers` = total fingers including the anchor)**
- The anchor is the contact (or contacts) that landed first and stayed down and still for at least 0.1 s.
- A new contact then lands to the left or right of the anchor (by the x difference) and lifts within `tapMaxDuration`, while the anchor stays down.
- When this happens, the gesture is recognized immediately. It can repeat during the session.

**Click (`click`)** — a physical press of the trackpad with N fingers on it (§14)
- `.possible` starts at session start. The rule's fingers are compared with the count of counted contacts at the press.
- The click is **recognized at release** if the press lasted at most `clickMaxDuration` and no contact moved more than `clickMaxMovement` while pressed. The fingers may stay on the pad after the release, and every further valid press in the session fires it again.
- It fails with `tooSlow` when held past `clickMaxDuration`, with `movedTooMuch` when the contacts move while pressed (a click-drag), and with `fingerCountChanged` when the press had another finger count. A session that ends without a press fails it with `notClicked`. After it fired, a bad press is only skipped.
- If a double-click rule with the same fingers, zone and scope exists, the click is **deferred** (§6.3).

**Double-click (`doubleClick`)**
- The recognizer needs two clicks (each valid as above). The second press must come within `doubleClickInterval` of the first release, with the same fingers, and its centroid must be within 0.1 of the first one's.
- The two clicks may happen in one session (the fingers stay down between them, which is the usual way) or in two sessions. Across sessions the engine keeps the first click as a pending record, like a double-tap's `pendingTap`.
- With no second press by the deadline it fails with `tooSlow`; a second press more than 0.1 away fails it with `movedTooMuch`.

**Long click (`longClick`)**
- It is **recognized** while the press is held, at `longClickDuration` after the press, if no contact moved more than `clickMaxMovement`. It fires once per press, so a later press in the same session can fire it again. Releasing early fails it (`tooShort`).
- Optional `repeatInterval`: after recognition, the gesture keeps firing while the press is held and still.
- With the defaults (`clickMaxDuration` = `longClickDuration`), a click and a long click on the same fingers never fire for the same press.

## 6. Arbitration

Several candidates may match one session, for example "2 fingers, Right Edge, slide" alongside "2 fingers, Whole Pad, swipe up".

### 6.1 Specificity score

Each candidate gets a score, and the score is used for ordering.

```
score = priority * 1_000_000                       // explicit Rule.priority (default 0)
      + (scope is app-specific ? 100_000 : 0)
      + Int((1 - zoneArea) * 10_000)               // smaller zone ⇒ more specific; Whole Pad area = 1
      + gestureSpecificity                          // doubleTap/doubleClick 30, tipTap 25, edgeSwipe 20, longPress/longClick 15, swipe8 12, swipe4 10, pinch/rotate 8, slide 5, tap/click 1
```

### 6.2 Resolution rules

1. **First to recognize wins**, *unless* a higher-scored candidate is still `.possible` and could still succeed. In that case, the lower candidate waits, up to the time the higher candidate needs. This is "require-to-fail".
   - Example: tap and long-press on the same fingers and zone. The tap resolves at lift, and the long-press resolves at 0.5 s, so they never conflict in time.
   - Example: a swipe up and a slide on the same zone and axis. Both cannot be valid at once. The editor flags this as a **conflict** (§9), and at runtime the higher score wins.
2. When a recognizer recognizes or begins, it **claims** the session. All other candidates fail with the reason `lostToHigherPriority`. Exception: discrete recognizers whose rule sets `allowsSimultaneous`, such as a long-press with repeat. This is v1.x and is not required.
3. A claimed session cannot be reclaimed. Additional frames go only to the claimant.
4. A continuous recognizer keeps the claim until the session ends.

### 6.3 Tap vs double-tap deferral

If a single-tap rule and a double-tap rule share fingers, zone and scope:
- The single tap is held for `doubleTapInterval`.
- If a second tap arrives in that time, only the double-tap fires.
- Otherwise the single tap fires after the delay.
- `mtctl listen` shows "waiting for possible double-tap…".

A click and a double-click rule that share fingers, zone and scope work the same way, with `doubleClickInterval` ("waiting for possible double-click…"). The system's click is swallowed either way (§14), so the user sees no click during the delay.

### 6.4 Built-in gesture overlap

Rules that duplicate an **enabled** built-in macOS gesture still run. The OS also acts on the same gesture, so the result is a double action. The engine does not handle this. The editor ([07](07-ui-ux.md)) and onboarding ([09 §4](09-system-integration.md#4-coexisting-with-built-in-gestures)) warn the user about it.

## 7. Claims and event suppression

The engine publishes **`ClaimState`** through an `Atomic<UInt64>`. Packed, it holds:
- `claimed: Bool`
- `suppressScroll: Bool`
- `suppressGestures: Bool`
- `suppressClicks: Bool`
- `clickArmed: Bool` (§14)
- `sessionSerial: UInt32`

Rules that drive the flags:
- **Slides, pinches and rotates in a zone** (continuous family) set `suppressScroll` and `suppressGestures` as soon as they become the top candidate after settling (`claimsEarly`). This happens before any movement threshold, so the page does not scroll by the volume strip.
- **Swipes** set `suppressScroll` and `suppressGestures` when they are recognized. Before that, a little scrolling may leak, which is acceptable. The rule option `claimEarly: true` makes swipes claim at settle time instead.
- **Taps** set `suppressClicks` when tap-to-click would produce a click with the same finger count. For example, a 2-finger tap rule suppresses the right click that tap-to-click would otherwise generate. The event tap swallows the `mouseDown`/`mouseUp` pair that arrives within 150 ms of the session end.
- **Clicks** (the click family) set `clickArmed` while a click rule could still use a press, so the event tap swallows the press itself. At the press, the winning click rule claims the session with `suppressClicks`, `suppressScroll` and `suppressGestures` (§14).
- The claim is cleared 100 ms after the session ends. Momentum scroll events that arrive after that are swallowed only if they carry the `scrollPhase`/`momentumPhase` from a suppressed sequence. The suppressor tracks this.

`EventSuppressor` ([09 §3](09-system-integration.md#3-event-tap-eventsuppressor)) reads `ClaimState` on every event.

## 8. Context: frontmost app and profiles

- `FrontmostAppObserver` streams the bundle ID of `NSWorkspace.frontmostApplication` into the engine as an `EngineContext` update.
- Rule resolution order:
  1. Rules in app-scoped profiles whose `include` contains the frontmost app.
  2. Rules in global profiles, unless the frontmost app is in that profile's `exclude` list.
- An app-scoped rule **shadows** a global rule that has the identical trigger (same fingers, zone, gesture). This gives per-app override semantics. Specificity handles all other overlaps.
- A profile can be set to "Disable all gestures in these apps". This is useful for games and remote-desktop apps.

## 9. Static conflict analysis (used by the editor)

`ConflictAnalyzer.analyze(ruleSet, systemGestures)` returns warnings. The checks are:

| Check | Example | Severity |
|---|---|---|
| Identical trigger and scope | Two rules: 3-finger tap, Whole Pad | Error. Only the higher priority fires |
| Overlapping zones, same fingers, mutually exclusive gestures | Swipe up and slide vertical, Right Edge | Warning |
| Tap and double-tap pair | Info: adds a delay of `doubleTapInterval` to the single tap |
| Duplicates a built-in gesture that is enabled | 4-finger swipe up while Mission Control (4 fingers) is on | Warning, with a "Turn off in System Settings" button |
| 2-finger rule on the Whole Pad | Breaks scrolling everywhere | Warning |
| 1-finger rule on the Whole Pad (except long-press in a zone) | Breaks normal pointing | Error. Saving is still allowed, with confirmation |
| 1-finger click, double-click or long click on the Whole Pad | Breaks normal clicking | Error |
| 2-finger click-family rule on the Whole Pad | Replaces secondary click | Warning |
| Click and double-click pair | Info: adds a delay of `doubleClickInterval` to the single click |

## 10. Engine API

```swift
public actor GestureEngine {
    public init(clock: any EngineClock = .monotonic, executorQueue: DispatchSerialQueue)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { get }

    public nonisolated let outputs: AsyncStream<EngineOutput>
    public nonisolated let claimState: ClaimStateCell        // Atomic wrapper, readable from any thread

    public func start(frames: AsyncStream<TouchFrame>)
    public func update(ruleSet: CompiledRuleSet)             // precompiled: zones resolved, indexes by fingerCount
    public func update(context: EngineContext)               // frontmost app, enabled, paused, dryRun, lastKeyDown
    public func process(_ frame: TouchFrame)                 // used by tests & replay (synchronous path)
    public func process(_ button: ButtonEvent)               // a physical press or release (§14); tests, replay, simulate
    public func tick(now: TimeInterval)                      // timer-driven: long-press, settle, double-tap deferral, session timeout
}
```

- **Timers:** The engine runs a lightweight tick every 16 ms on its own executor, but **only while a session or deferral is active**. Ticks stop when idle, so idle CPU stays near 0.
- **Clock:** `EngineClock` is a protocol. Tests use a `ManualClock`, and replay uses the frame timestamps.
- **`CompiledRuleSet`:** Rules are precompiled whenever the config changes. Precompiling resolves zone references, merges thresholds (global, then rule), indexes rules by finger count, and precomputes scores.
- **Dry run:** `context.dryRun` (global) or `rule.dryRun` marks `GestureEvent.dryRun = true`. The dispatcher skips execution, but logs the event and shows it in the HUD. Suppression still applies in dry run, so testing feels realistic.

## 11. Implementation notes (M2)

M2 implements §1–8 and §10 for tap, double-tap, long-press, swipe and edge-swipe. Slide, pinch, rotate and tip-tap rules compiled as invalid ("not supported yet") until M4 (§12). `ConflictAnalyzer` (§9) arrived in M4. Where the code settles a question the sections above leave open, it does this:

**Sessions and counting (§2–3)**
- A session lives while at least one *counted* contact is down. Palms and contacts in the bottom ignore margin neither open nor hold a session; they stay excluded, by touch ID, until they lift. A palm resting on the pad therefore does not stop taps from ending.
- A contact is a palm if `size > palmSizeThreshold` or `majorAxis > palmAxisThreshold` (new key, default 30 mm). A finger that grows into a palm stops counting. `edgeIgnoreMargin` is a `Thresholds` key (default 0). Both checks are off when `Settings.palmRejection` is off.
- A timed-out session (no frame for 250 ms) ends at the time of its last frame.
- When the settled count **drops** (fingers lifting), recognizers that tolerate lifting keep running: taps, an armed `.onLift` swipe and a recognized long-press. Other `.possible` recognizers fail with `fingerCountChanged`.
- Tap-family candidates are selected against `maxFingerCount`: first at the first settle, again whenever the maximum grows (the old ones fail with `fingerCountChanged`), and at session end for taps that lift before settling.
- `ignoreAfterTyping` comes from `Settings.ignoreAfterTypingMs`; `EngineContext.lastKeyDown` is in the frame timebase.

**Recognizers (§5)**
- `update` and `sessionEnded` return at most one `RecognizerSignal?` (a continuous recognizer folds several steps into one `.step(n)`). Recognizers also report `toleratesLift`.
- `FailReason.tooShort` carries a unit (`seconds` or `distance`). Summaries read like "moved 6% > 3%", "took 250 ms > 200 ms", "held 300 ms < 500 ms".
- Swipe: a **cardinal** direction is a 4-way swipe (ratio test); a **diagonal** direction is an 8-way swipe (±22.5° sector). Distance and `swipeMaxDuration` are measured from the moment the settled count was first reached, so movement during the settle window counts. Crossing the distance after `swipeMaxDuration` fails with `tooSlow`.
- Edge-swipe: the band test (`edgeWidth`, short-axis units) runs at candidate selection. A session that starts outside the band never makes the rule a candidate (`notAtEdge`).
- Long-press is timed from the settle. Repeats stop while the finger count differs from the trigger's or the fingers move more than `tapMaxMovement`.
- Double-tap: the second tap must **start** within `doubleTapInterval` of the first tap's lift. "Centroid" is the mean start position of the tap's contacts. A pending first tap never expires while a session is in progress on that device.

**Zones (§4)**
- Boundaries are inclusive at the start and exclusive at the end. An edge that lies on the pad border is open-ended, because contacts at the border can read slightly outside 0…1 (03 §8).
- Up to 64 zones are tracked (one bit each); `.stay` fails with `leftZone` as soon as any counted contact is outside the zone.

**Arbitration and claims (§6–7)**
- Candidates are kept sorted by score (ties by rule order). The highest-scored active candidate decides: if it recognized, it wins; if it is still possible, everything below waits. Tap deferral (§6.3) is this same rule, with an armed double-tap as the higher candidate that is still possible after the session ends. A deferred tap fires when its double-tap expires or fails, and is dropped (`deferralCancelled`) when the double-tap completes.
- `suppressClicks` is set for 1- and 2-finger tap-family winners (tap-to-click makes no click for 3+ fingers). Since M5 the claim skips clicks when the system's tap to click is off (`EngineContext.tapToClick`, §13). A click-suppressing claim clears 150 ms after the session ends, to cover the tap-to-click pair; other claims clear after 100 ms.
- `claimEarly: true` on a swipe claims (scroll and gestures) when the rule is the top candidate at settle.
- Replacing the rule set during a session makes the rest of that session ignored; the new rules apply from the next session.
- A rule whose profile does not exist runs in the profile named "Default" (or a synthetic global one). Rules with an invalid finger count or a missing zone are skipped and listed as `invalid` in the snapshot.

**API (§10)**
- `GestureEngine.init(clock:executorQueue:autoTick:)`: tests pass `autoTick: false` and call `tick(now:)` themselves. `process(_:)` and `tick(now:)` also return the outputs they produced (`@discardableResult`).
- `EngineContext.devices` holds each device's aspect ratio and built-in flag (`DeviceTraits`); unknown devices use 16:10.
- Ticks use `clock.now` plus the offset to the latest frame's timestamp, so any clock lines up with the MultitouchSupport timebase.
- `EngineOutput.snapshot` carries the NOW values (settled and maximum count, centroid, translation, spread ratio, duration, start zones, claim), the candidates (state, progress, fire count, waiting flag) and the excluded rules with an `ExclusionReason`. `EngineOutput.diagnostic` reports session start and end, candidate failures, claims and deferrals.
- Test support: `EngineHarness` lives in the `EngineTestSupport` target (not in the product). Since M3, `TouchScript` is its own library target, because `mtctl simulate` uses it (docs/02 §2, docs/11 §2).

## 12. Implementation notes (M4)

M4 adds slide, pinch, rotate and tip-tap (each in its own file under `Recognizers/`) and the static conflict analysis. Where the code settles a question the sections above leave open, it does this:

**Features (§2)**
- `rotation` is computed: each frame, the mean angle change of the contacts around the centroid (short-axis geometry, unwrapped), accumulated in degrees, counter-clockwise positive. `scale` (new) is the spread ratio accumulated across finger-count changes; the snapshot's `spreadRatio` reports it. Both re-base like `translation`, so a finger landing or lifting does not make them jump.

**Slide (§5.2)**
- It begins when the movement along its axis reaches `slideActivation` with the axis at least 1.5× the other. It **fails** with `wrongMotion` if the other axis reaches `slideActivation` and dominates 1.5× first, so a swipe along the other axis (or nothing) can win instead of waiting for lift.
- Steps are measured from the start of the slide (the activation distance counts), so a slide of distance *d* gives `floor(d / slideStep)` steps; `2-finger slide up 25%` gives 6 on a 16:10 pad. Positions are `Float`, so a step that is short by less than 0.0001 still counts.
- `slideAcceleration`: the step shrinks linearly from 1.0× at 0.2 short-axis units/s to 0.5× at 1.0 units/s and above.
- `.stay` zones: a slide that already won ends (`continuousEnded`, then `leftZone`) when a finger leaves the zone; `.start` slides continue.

**Pinch and rotate (§5.2)** — shared by `MagnitudeTracker`
- Discrete: recognized at `pinchMinScale` (spread ratio) or `rotateMinAngleDeg`; the opposite direction past the same threshold fails with `wrongMotion`; a centroid translation of `swipeMinDistance` before recognition fails them (`movedTooMuch`). Rotate gets the same translation guard as pinch.
- Each fails with `wrongMotion` once the *other* motion reached its own threshold first (a pinch fails after the fingers turned 20°, a rotation after the spread changed 25%), so a pinch and a rotate rule on the same fingers never wait on each other until lift.
- Continuous (`continuous: true`): begins at half the threshold in either direction, then steps every half threshold; the configured direction is +1, the opposite −1 (a "pinch out" zoom rule zooms back when the fingers pinch in).
- Slides, pinches and rotates in a zone claim early (§7); on the Whole Pad they claim when they begin or recognize. `trigger.claimEarly` overrides both.

**Tip-tap (§5.2)**
- A tip-tap rule is a candidate when the settled count equals the **anchor** count (`fingers − 1`) and survives the count going up by the tapping finger and back down. A 1-finger tip-tap is invalid.
- The tapping finger must land at least 0.1 s after the last anchor finger, lift within `tapMaxDuration` and move at most `tapMaxMovement`. Its side is its start x against the anchors' centroid. It fires as the tap lifts and repeats in the same session.
- A moving or lifting anchor fails it (`movedTooMuch`, `interruptedByLift`); a tapping finger held too long fails it (`tooSlow`), and so does a tap on the wrong side (`wrongMotion`). After it fired, these only stop the repeats.
- Its claim suppresses clicks (tap-to-click of the tapping finger) as well as scrolling and gestures.

**Arbitration (§6)**
- A continuous candidate that began but waits for a higher candidate is frozen (no steps). When it wins, its accumulated movement turns into steps on the next update. If it only wins at session end, it fires `continuousBegan` and `continuousEnded`.
- An early claim is also taken later in the session, when the claiming candidate becomes the top one after a higher candidate failed (for example a 2-finger double-tap in the same zone that fails on movement).
- `FailReason` adds `wrongMotion(actual:expected:)` and the unit `.degrees` for `tooShort`.

**Conflict analysis (§9)** — `ConflictAnalyzer` in `ConfigStore`, with `SystemGesture` in `ConfigModel` (both pure, so they are table-tested). Only enabled rules are analysed. The runtime analyses every loaded config: each warning or error becomes a log line (`CONFIG  Conflict: ⚠ "Rule": …`) and one `config.conflicts` issue in the menu and status file. `Options.systemGestures` supplies the built-in gestures (tests pass a fixed list).
- Identical trigger and scope: same profile, fingers, zone, zone mode and gesture → error on the later rule.
- Overlapping zones with exclusive gestures: a slide against a swipe, edge-swipe or slide sharing an axis (diagonal swipes use both axes), same fingers, zones that share area, scopes that can be active together → warning.
- Tap/double-tap pair (same fingers and zone) → info (a new severity, `ℹ`).
- Duplicates an enabled built-in gesture: **warning** when Magic Touch can't suppress it (Dock gestures, Look up, smart zoom, Notification Center, three-finger drag), **info** when it can (two-finger pinch/rotate, secondary click, tap to click).
- 2-finger swipe or slide on the Whole Pad → warning; 1-finger tap, double-tap, long-press, swipe or slide on the Whole Pad → error.

## 13. Implementation notes (M5)

**Profiles (§8)** — resolution was in place since M2 (`CandidateFilter`): app-scoped profiles that include the frontmost app, then global profiles that don't exclude it; an enabled `disableIn(apps:)` profile that lists the app excludes every rule (`disabledInApp`); an active app-scoped rule shadows an active global rule with the same fingers, zone and gesture (`shadowed`). A `disableIn` profile's own rules run everywhere except in its listed apps. M5 adds:
- `CompiledRuleSet.profileActivity(frontmost:)` → `ProfileActivity {app, active, disabledBy}`, the same resolution as a value (app-specific profiles first), for the status file, `mtctl simulate`/`doctor` and the log. A test checks that it agrees with the engine.
- `mtctl simulate --frontmost` prints the profiles it resolved; `--via-app --frontmost` plays the gesture in the app with that app frontmost.

**Context (§10)**
- `EngineContext.tapToClick` (default `true`): when `false`, tap-family and tip-tap claims don't set `suppressClicks` (no click to swallow).
- `GestureEngine(keyActivity:)`: the keyboard tap's `KeyActivityCell`, read at every frame and converted to the frame timebase (docs/09 §12). `EngineContext.lastKeyDown` still works (tests use it); the later of the two counts.
- `GestureEngine.reset()` drops every session, pending double-tap and deferred tap without firing anything and clears the claim. The runtime calls it when the system sleeps, the user switches away or the screen locks; the context is then paused until they end.

## 14. Physical clicks (M7)

The click family (click, double-click, long click) works like the tap family, but it is triggered by a **press** of the trackpad instead of a touch and lift. Planned for M7 ([12](12-roadmap.md#m7--click-gestures)).

**Where the press comes from**
- `MTTouch` carries no button state ([03 §2](03-touch-input.md#2-c-declarations-cmultitouchincludecmultitouchh)). The press is the unmarked `leftMouseDown`/`rightMouseDown` (and its up) that the event tap already receives ([09 §3](09-system-integration.md#3-event-tap-eventsuppressor)). A 2-finger press or a corner press arrives as a `rightMouseDown` (secondary click); both count as a press.
- The tap callback writes every unmarked down and up into a `ButtonActivityCell` (atomics: phase, primary or secondary, the event timestamp in the frame timebase, and a sequence number). It does not log or hop actors, as with `KeyActivityCell` ([09 §12](09-system-integration.md#12-implementation-notes-m5)).
- `GestureEngine(buttonActivity:)` reads the cell on every frame and tick, and turns new entries into `ButtonEvent`s. Tests, `mtctl simulate` and `mtctl replay` feed the same events through `process(_ button:)`, so the engine stays deterministic.

```swift
public struct ButtonEvent: Sendable, Codable {
    public var timestamp: TimeInterval   // frame timebase
    public var phase: Phase              // .down, .up
    public var button: Button            // .primary, .secondary
}
```

**What counts as a press**
- A down is a press only while a session has at least one counted contact. It goes to that session's device. If several devices have a session, it goes to the one whose contact landed last.
- A down with no session in progress is ignored. Tap to click posts its click just after the session ends, so a tap never becomes a press.
- A CGEvent does not say which device produced it. A click on an external mouse while fingers rest on the trackpad therefore counts as a press. This is a known limitation.
- A press during a session fails every tap-family candidate (tap, double-tap, long-press, tip-tap) with `clicked`: a physical click is not a tap.

**Arming: swallowing the system's click**
- The tap callback must decide at the down, before the engine has seen it. So the engine publishes `ClaimState.clickArmed`, recomputed on every frame. It is true while both of these hold:
  - the session is unclaimed, or is claimed by a click-family rule, and
  - a click-family candidate is still `.possible` for the **current** count of counted contacts (not the settled count, so a press right after the fingers land is covered) and the current zones.
- The flag clears on the frame that ends the session.
- When the callback sees an unmarked down while `clickArmed` is set, it swallows the down and its paired up (the same pairing as tap-to-click suppression), and counts it in `suppression.clicks`.
- At the press, the highest-scored click-family candidate that matches the press's finger count takes the session (`suppressClicks`, `suppressScroll`, `suppressGestures`, reported as an early claim). Gesture events, including pressure (type 34) and the Force Click "Look up", are swallowed while claimed. Every candidate outside the click family fails with `lostToHigherPriority`; the click candidates keep arbitrating among themselves, so a click still waits for a possible double-click.
- The rule fires at the release (click), after the deferral (click with a double-click partner), or while held (long click). If the click then fails, for example because the fingers dragged while pressed, the swallowed click is **lost**: nothing is posted in its place. The activity log writes a `MISSED` line with the reason, such as "moved 6% > 3% while pressed". This is the cost of swallowing at the press. Keep click rules off 1-finger Whole Pad triggers (§9).
- When no click rule is armed, presses pass through untouched, and click-drag, selection and Force Click keep working.

**Implementation notes (M7).** Where the code settles a question the text above leaves open, it does this:
- `ButtonActivityCell` (in `TouchCore`) holds the last press and the last release as two atomics (the uptime bit pattern with bit 0 as the button); `ButtonActivityReader` reports each new one once and starts at the cell's current state. `GestureEngine` reads it before every frame and every tick, converts the times with the frame offset and calls `EngineCore.process(_ button:)`. `EngineInput` (`.frame` or `.button`) is what `TouchScript.inputs()`, `MTRecording.inputs`, `EngineHarness.run(inputs:)` and `MagicTouchRuntime.play(inputs:)` play.
- `Session.presses` keeps every `Press` (down and up time, finger count, centroid, movement since the press). The tracker updates the movement of a held press on every frame. A session that ends while pressed closes the press at its end time.
- A press settles a pending finger count at once, so a press right after the fingers land counts them all. It emits the diagnostics `pressed(fingers:)` and `released(held:)`.
- `clickArmed` is recomputed after every frame, tick, press and release: a click-family candidate that can still use a press (`acceptsPress`) for the current count, or, before the count settles, a click rule for the raw count that passes the candidate checks. A session claimed by a non-click rule, or ignored after typing, is never armed.
- A click candidate that has seen no press (`awaitsPress`) does not hold back require-to-fail arbitration (§6.2), so a zone click rule never delays a swipe or tap on the same fingers. When another rule wins, the click candidate fails with `lostToHigherPriority` and presses pass to the system again.
- After a press, tap-family candidates (tap, double-tap, long-press, tip-tap) are not added any more, and with a click claim no other non-click candidate joins either.
- The arming check costs O(rules for the current count) per frame; `mtctl bench` includes click rules (docs/11 §6).
