#!/bin/bash
# End-to-end acceptance suite (docs/13 §6): synthetic gestures through the real engine and the
# real actions (`mtctl simulate --execute`), each checked with an effect probe.
#
# Runs locally on a Mac where the terminal app has Accessibility. It is built to run while
# someone is working on the same Mac:
#   - Clicks and keystrokes are swallowed by `mtctl watch-events --swallow`, so they are observed
#     but never reach an app. A harmless F18 canary proves the probe is live first.
#   - Mission Control and App Exposé (Dock notifications) can't be swallowed: each runs once and
#     is closed again by sending the same notification.
#   - Spaces: next, then previous.
#   - The volume, apps the script launched and marker files are restored or removed at the end.
#   - The pause-url case (M5) pauses the running app through magictouch://pause?minutes=1 and
#     resumes it (cleanup resumes it too if the script stops early).
#   - The suppression case (M4) needs the Debug app running (make run): it plays a claimed session
#     through the app with `simulate --via-app` and posts 1-pixel test scrolls that carry a test
#     marker; the swallowing probe drops any that get past the app's event tap.
#   - The click-suppression case (M7) does the same with one test press (`probe click`) while a
#     click rule is armed in the app.
#
# Usage: make e2e   (or MTCTL=path/to/mtctl scripts/e2e.sh)
set -uo pipefail

cd "$(dirname "$0")/.."
MTCTL="${MTCTL:-Packages/MagicTouchKit/.build/debug/mtctl}"
CONFIG="scripts/e2e-config.json"
RUN_ID="mt-e2e-$$-$RANDOM"
export MT_E2E_DIR="/tmp/$RUN_ID"
mkdir -p "$MT_E2E_DIR"

PASSED=0
FAILED=0
SKIPPED=0
FAILURES=()

pass() { PASSED=$((PASSED + 1)); printf 'PASS  %-20s %s\n' "$1" "$2"; }
fail() { FAILED=$((FAILED + 1)); FAILURES+=("$1"); printf 'FAIL  %-20s %s\n' "$1" "$2"; }
skip() { SKIPPED=$((SKIPPED + 1)); printf 'SKIP  %-20s %s\n' "$1" "$2"; }
note() { printf '      %s\n' "$*"; }

# ---------------------------------------------------------------------------- preflight

if [[ ! -x "$MTCTL" ]]; then
  echo "mtctl not found at $MTCTL — run make mtctl" >&2
  exit 1
fi
DOCTOR=$("$MTCTL" doctor --json --quick 2>/dev/null)
if [[ "$(jq -r '.terminalAccessibility' <<<"$DOCTOR")" != "true" ]]; then
  echo "✘ Accessibility is not granted to $(jq -r '.terminalApp' <<<"$DOCTOR") — mtctl can't post events." >&2
  echo "  Open System Settings ▸ Privacy & Security ▸ Accessibility and enable it, or run mtctl doctor --fix." >&2
  exit 4
fi
if ! "$MTCTL" validate "$CONFIG" >/dev/null; then
  echo "✘ $CONFIG is invalid:" >&2
  "$MTCTL" validate "$CONFIG" >&2
  exit 2
fi

VOLUME_BEFORE=$(osascript -e 'output volume of (get volume settings)')
MUTED_BEFORE=$(osascript -e 'output muted of (get volume settings)')
TERMINAL_WAS_RUNNING=0; pgrep -x Terminal >/dev/null && TERMINAL_WAS_RUNNING=1
TEXTEDIT_WAS_RUNNING=0; pgrep -x TextEdit >/dev/null && TEXTEDIT_WAS_RUNNING=1
PROBE_PID=""

cleanup() {
  [[ -n "$PROBE_PID" ]] && kill -INT "$PROBE_PID" 2>/dev/null && wait "$PROBE_PID" 2>/dev/null
  osascript -e "set volume output volume $VOLUME_BEFORE" -e "set volume output muted $MUTED_BEFORE"
  if [[ $TERMINAL_WAS_RUNNING == 0 ]] && pgrep -x Terminal >/dev/null; then
    "$MTCTL" probe quit com.apple.Terminal --force >/dev/null
  fi
  if [[ $TEXTEDIT_WAS_RUNNING == 0 ]] && pgrep -x TextEdit >/dev/null; then
    "$MTCTL" probe quit com.apple.TextEdit --force >/dev/null
  fi
  # Never leave the app paused by the pause-url case.
  if [[ -n "${RESTORE_RESUME:-}" && -n "${APP_PATH:-}" ]]; then open -g -a "$APP_PATH" "magictouch://resume"; fi
  rm -rf "$MT_E2E_DIR"
}
trap cleanup EXIT

echo "# Magic Touch e2e — $(date '+%Y-%m-%d %H:%M:%S') — $(sw_vers -productName) $(sw_vers -productVersion), $(uname -m)"
echo "# mtctl $("$MTCTL" version | awk '{print $2}'), config $CONFIG, terminal $(jq -r '.terminalApp' <<<"$DOCTOR")"
echo

# ------------------------------------------------------------------------------ helpers

# simulate NAME GESTURE [args…]: runs the gesture with --execute and keeps the JSON lines.
simulate() {
  local name=$1 gesture=$2
  shift 2
  SIM_OUT="$MT_E2E_DIR/$name.json"
  "$MTCTL" simulate "$gesture" --config "$CONFIG" --execute --json "$@" >"$SIM_OUT" 2>&1
  SIM_STATUS=$?
}

# The action line of the last simulation, and whether it ran.
action_line() { grep '"event":"action"' "$SIM_OUT" | head -1; }
action_ok() { [[ "$(action_line | jq -r '.ok' 2>/dev/null)" == "true" ]]; }
action_rule() { action_line | jq -r '.rule' 2>/dev/null; }
action_details() { action_line | jq -r '.details | join("; ")' 2>/dev/null; }

# start_probe [--swallow]: starts watch-events and waits until a harmless F18 canary shows up.
start_probe() {
  PROBE_OUT="$MT_E2E_DIR/probe-$RANDOM.txt"
  "$MTCTL" watch-events "$@" --for 20s >"$PROBE_OUT" 2>&1 &
  PROBE_PID=$!
  for _ in $(seq 1 50); do grep -q '^#' "$PROBE_OUT" 2>/dev/null && break; sleep 0.1; done
  for _ in 1 2 3; do
    "$MTCTL" run-action '{"type":"keyShortcut","keys":"f18"}' >/dev/null
    for _ in $(seq 1 20); do grep -q 'keyCode=79' "$PROBE_OUT" && return 0; sleep 0.1; done
  done
  return 1
}

stop_probe() {
  sleep 0.5
  kill -INT "$PROBE_PID" 2>/dev/null
  wait "$PROBE_PID" 2>/dev/null
  PROBE_PID=""
}

# probe_events: the events the probe saw after the canary.
probe_events() { grep -v -e '^#' -e 'keyCode=79' "$PROBE_OUT"; }

# ------------------------------------------------------------------------------- cases

# 1. 3-finger tap → middle click (swallowed).
if start_probe --swallow; then
  simulate middle-click "3-finger tap"
  stop_probe
  if action_ok && [[ "$(action_rule)" == "Middle Click" ]] && probe_events | grep -q 'otherMouseDown button=2' \
    && probe_events | grep -q 'otherMouseUp button=2'; then
    pass middle-click "3-finger tap → $(probe_events | tr '\n' ',' | sed 's/,$//')"
  else
    fail middle-click "rule=$(action_rule) events=[$(probe_events | tr '\n' ',')]"
  fi
else
  stop_probe; fail middle-click "watch-events probe did not start"
fi

# 2. 3-finger swipe down in Top Edge → ⌘W (swallowed).
if start_probe --swallow; then
  simulate close-tab "3-finger swipe down" --zone "Top Edge"
  stop_probe
  if action_ok && probe_events | grep -q 'keyDown keyCode=13 flags=cmd' && probe_events | grep -q 'keyUp keyCode=13'; then
    pass close-tab "3-finger swipe down @Top Edge → $(probe_events | tr '\n' ',' | sed 's/,$//')"
  else
    fail close-tab "rule=$(action_rule) events=[$(probe_events | tr '\n' ',')]"
  fi
else
  stop_probe; fail close-tab "watch-events probe did not start"
fi

# 3. 4-finger swipe up → Mission Control (Dock notification), then close it again.
simulate mission-control "4-finger swipe up"
if action_ok && [[ "$(action_rule)" == "Mission Control" ]] && action_details | grep -q 'com.apple.expose.awake'; then
  pass mission-control "4-finger swipe up → $(action_details)"
else
  fail mission-control "$(action_line)"
fi
sleep 1.2
"$MTCTL" run-action '{"type":"system","command":"missionControl"}' >/dev/null   # toggle it closed
sleep 1

# 4. 4-finger swipe down → App Exposé (Dock notification), then close it again.
simulate app-expose "4-finger swipe down"
if action_ok && [[ "$(action_rule)" == "App Exposé" ]] && action_details | grep -q 'com.apple.expose.front.awake'; then
  pass app-expose "4-finger swipe down → $(action_details)"
else
  fail app-expose "$(action_line)"
fi
sleep 1.2
"$MTCTL" run-action '{"type":"system","command":"appExpose"}' >/dev/null
sleep 1

# 5–6. 4-finger swipe left/right → next, then previous Space (observed, not swallowed).
if start_probe; then
  simulate next-space "4-finger swipe left"
  NEXT_OK=0; action_ok && [[ "$(action_rule)" == "Next Space" ]] && NEXT_OK=1
  sleep 1
  simulate previous-space "4-finger swipe right"
  PREV_OK=0; action_ok && [[ "$(action_rule)" == "Previous Space" ]] && PREV_OK=1
  stop_probe
  if [[ $NEXT_OK == 1 ]] && probe_events | grep -q 'keyDown keyCode=124 flags=ctrl'; then
    pass next-space "4-finger swipe left → ⌃→ ($(probe_events | grep 'keyCode=124' | head -1))"
  else
    fail next-space "events=[$(probe_events | tr '\n' ',')]"
  fi
  if [[ $PREV_OK == 1 ]] && probe_events | grep -q 'keyDown keyCode=123 flags=ctrl'; then
    pass previous-space "4-finger swipe right → ⌃← ($(probe_events | grep 'keyCode=123' | head -1))"
  else
    fail previous-space "events=[$(probe_events | tr '\n' ',')]"
  fi
else
  stop_probe; fail next-space "watch-events probe did not start"; fail previous-space "probe did not start"
fi

# 7. 2-finger swipe up in Left Edge → open Terminal.
if [[ $TERMINAL_WAS_RUNNING == 1 ]]; then note "Terminal was already running; the probe only checks it still runs"; fi
simulate launch-terminal "2-finger swipe up" --zone "Left Edge"
for _ in $(seq 1 30); do pgrep -x Terminal >/dev/null && break; sleep 0.2; done
if action_ok && [[ "$(action_rule)" == "Launch Terminal" ]] && pgrep -x Terminal >/dev/null; then
  pass launch-terminal "2-finger swipe up @Left Edge → pgrep -x Terminal = $(pgrep -x Terminal | head -1)"
else
  fail launch-terminal "$(action_line)"
fi
if [[ $TERMINAL_WAS_RUNNING == 0 ]]; then "$MTCTL" probe quit com.apple.Terminal --force >/dev/null; fi

# 8. 1-finger long-press in Top-Left Corner → shell marker file.
simulate shell-marker "1-finger long-press" --zone "Top-Left Corner"
if action_ok && [[ -f "$MT_E2E_DIR/shell-marker" ]]; then
  pass shell-marker "1-finger long-press @Top-Left → $MT_E2E_DIR/shell-marker exists"
else
  fail shell-marker "$(action_line)"
fi

# 9. 2-finger long-press in Top-Left Corner → AppleScript marker file.
simulate applescript-marker "2-finger long-press" --zone "Top-Left Corner"
if action_ok && [[ -f "$MT_E2E_DIR/applescript-marker" ]]; then
  pass applescript-marker "2-finger long-press @Top-Left → $MT_E2E_DIR/applescript-marker exists"
else
  fail applescript-marker "$(action_line)"
fi

# 10. 2-finger double-tap in Bottom Edge → volume up (from 50%).
osascript -e 'set volume output volume 50' -e 'set volume output muted false'
simulate volume-up "2-finger double-tap" --zone "Bottom Edge"
sleep 0.5
VOLUME_AFTER=$(osascript -e 'output volume of (get volume settings)')
if action_ok && [[ $VOLUME_AFTER -gt 50 ]]; then
  pass volume-up "2-finger double-tap @Bottom Edge → output volume 50 → $VOLUME_AFTER"
else
  fail volume-up "volume 50 → $VOLUME_AFTER; $(action_line)"
fi

# 11. 3-finger swipe left in Right Edge → left half (a TextEdit document the script opens).
DOC="$MT_E2E_DIR/window-test.txt"
echo "Magic Touch e2e window test" >"$DOC"
open -a TextEdit "$DOC"
for _ in $(seq 1 50); do [[ "$("$MTCTL" probe frontmost)" == "com.apple.TextEdit" ]] && break; sleep 0.1; done
sleep 0.5
if [[ "$("$MTCTL" probe frontmost)" == "com.apple.TextEdit" ]]; then
  simulate left-half "3-finger swipe left" --zone "Right Edge"
  sleep 0.5
  WINDOW=$("$MTCTL" probe window --app com.apple.TextEdit)
  if action_ok && [[ "$(jq -r '.leftHalf' <<<"$WINDOW")" == "true" ]]; then
    pass left-half "3-finger swipe left @Right Edge → TextEdit frame $(jq -c '.frame' <<<"$WINDOW") = left half of $(jq -c '.visible' <<<"$WINDOW")"
  else
    fail left-half "window=$WINDOW; $(action_line)"
  fi
  "$MTCTL" run-action '{"type":"window","command":"close"}' >/dev/null
else
  fail left-half "TextEdit did not come to the front (frontmost: $("$MTCTL" probe frontmost))"
fi

# 12. Negative: a 3-finger tap that moves too much fires nothing (exit code 3), dry run.
"$MTCTL" simulate "3-finger swipe up" --at 0.5,0.2 --config "$CONFIG" --json >"$MT_E2E_DIR/negative.json" 2>&1
NEG_STATUS=$?
if [[ $NEG_STATUS == 3 ]] && grep -q '"code":"movedTooMuch"' "$MT_E2E_DIR/negative.json"; then
  pass no-fire "3-finger swipe up → Middle Click failed: movedTooMuch, exit 3"
else
  fail no-fire "exit $NEG_STATUS"
fi

# ------------------------------------------------------------------------------- M4 cases

# 13–14. Volume Strip: a 2-finger slide in Right Edge steps the volume (6 steps for 25% on a
# 16:10 pad). How far the volume moves depends on the macOS version. Up to macOS 26 one volume key
# is 1/16 (6.25%), so 50 → ~87 / ~12. On macOS 27 one key is 1/64 (~1.6%), and keys posted
# back to back are merged, so the six steps can land anywhere from one step (50 → 52 / 48) to six
# (50 → ~60 / ~40). Either passes.
# volume_stepped DIRECTION VOLUME: VOLUME is 50 moved up or down by one of those amounts.
volume_stepped() {
  local delta=$(($2 - 50))
  [[ $1 == down ]] && delta=$((-delta))
  ((delta >= 30 && delta <= 45)) || ((delta >= 2 && delta <= 14))
}
osascript -e 'set volume output volume 50' -e 'set volume output muted false'
simulate volume-strip-up "2-finger slide up 25%" --zone "Right Edge"
sleep 0.5
VOLUME_AFTER=$(osascript -e 'output volume of (get volume settings)')
STEPS=$(grep -c '"event":"action"' "$SIM_OUT")
if action_ok && [[ "$(action_rule)" == "Volume Strip" && $STEPS == 6 ]] && volume_stepped up "$VOLUME_AFTER"; then
  pass volume-strip-up "2-finger slide up 25% @Right Edge → $STEPS steps, output volume 50 → $VOLUME_AFTER"
else
  fail volume-strip-up "steps=$STEPS volume 50 → $VOLUME_AFTER; $(action_line)"
fi
osascript -e 'set volume output volume 50'
simulate volume-strip-down "2-finger slide down 25%" --zone "Right Edge"
sleep 0.5
VOLUME_AFTER=$(osascript -e 'output volume of (get volume settings)')
STEPS=$(grep -c '"event":"action"' "$SIM_OUT")
if action_ok && [[ "$(action_rule)" == "Volume Strip" && $STEPS == 6 ]] && volume_stepped down "$VOLUME_AFTER"; then
  pass volume-strip-down "2-finger slide down 25% @Right Edge → $STEPS steps, output volume 50 → $VOLUME_AFTER"
else
  fail volume-strip-down "steps=$STEPS volume 50 → $VOLUME_AFTER; $(action_line)"
fi
osascript -e "set volume output volume $VOLUME_BEFORE"

# 15–18. Pinch in/out and rotate cw/ccw → their shortcuts (swallowed).
# key_case NAME GESTURE RULE KEYCODE: one simulate under the live probe, checked by rule and key.
key_case() {
  local name=$1 gesture=$2 rule=$3 code=$4
  simulate "$name" "$gesture"
  local ok=0 rule_seen
  rule_seen=$(action_rule)
  action_ok && [[ "$rule_seen" == "$rule" ]] && ok=1
  KEY_RESULTS+=("$name|$ok|$rule_seen|$code|$gesture")
}
KEY_RESULTS=()
if start_probe --swallow; then
  key_case pinch-in "2-finger pinch in" "Zoom Out" 27
  key_case pinch-out "2-finger pinch out" "Zoom In" 24
  key_case rotate-cw "2-finger rotate cw 45" "Rotate Right" 30
  key_case rotate-ccw "2-finger rotate ccw 45" "Rotate Left" 33
  stop_probe
  for item in "${KEY_RESULTS[@]}"; do
    IFS='|' read -r name ok rule code gesture <<<"$item"
    if [[ $ok == 1 ]] && probe_events | grep -q "keyDown keyCode=$code flags=cmd"; then
      pass "$name" "$gesture → \"$rule\" → $(probe_events | grep "keyDown keyCode=$code" | head -1)"
    else
      fail "$name" "rule=$rule events=[$(probe_events | tr '\n' ',')]"
    fi
  done
else
  stop_probe
  for name in pinch-in pinch-out rotate-cw rotate-ccw; do fail "$name" "watch-events probe did not start"; done
fi

# 19–20. Tip-tap left/right → mouse back (button 3) / forward (button 4), swallowed.
if start_probe --swallow; then
  simulate tip-tap-left "tip-tap left"
  LEFT_RULE=$(action_rule); LEFT_OK=0; action_ok && LEFT_OK=1
  simulate tip-tap-right "tip-tap right"
  RIGHT_RULE=$(action_rule); RIGHT_OK=0; action_ok && RIGHT_OK=1
  stop_probe
  if [[ $LEFT_OK == 1 && "$LEFT_RULE" == "Back" ]] && probe_events | grep -q 'otherMouseDown button=3'; then
    pass tip-tap-left "tip-tap left → \"Back\" → $(probe_events | grep 'otherMouseDown button=3' | head -1)"
  else
    fail tip-tap-left "rule=$LEFT_RULE events=[$(probe_events | tr '\n' ',')]"
  fi
  if [[ $RIGHT_OK == 1 && "$RIGHT_RULE" == "Forward" ]] && probe_events | grep -q 'otherMouseDown button=4'; then
    pass tip-tap-right "tip-tap right → \"Forward\" → $(probe_events | grep 'otherMouseDown button=4' | head -1)"
  else
    fail tip-tap-right "rule=$RIGHT_RULE events=[$(probe_events | tr '\n' ',')]"
  fi
else
  stop_probe; fail tip-tap-left "watch-events probe did not start"; fail tip-tap-right "probe did not start"
fi

# 21. Conflicts: mtctl validate reports every docs/04 §9 scenario (exit 2: there are errors).
"$MTCTL" validate scripts/e2e-conflicts.json >"$MT_E2E_DIR/conflicts.txt" 2>&1
CONFLICT_STATUS=$?
FOUR_VERT=$(defaults read com.apple.AppleMultitouchTrackpad TrackpadFourFingerVertSwipeGesture 2>/dev/null || echo 2)
MISSING=()
grep -q '✘ rules\[1\] "Tap B": same trigger as "Tap A"' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(identical)
grep -q '⚠ rules\[3\] "Strip Slide": competes with "Strip Swipe"' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(overlap)
grep -q 'ℹ rules\[4\] "Corner Tap": waits' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(tap-pair)
grep -q '⚠ rules\[7\] "Pad Swipe": a 2-finger swipe on the Whole Pad' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(two-finger)
grep -q '✘ rules\[8\] "Pad Hold": a 1-finger' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(one-finger)
if [[ $FOUR_VERT == 2 ]]; then
  grep -q '⚠ rules\[6\] "Four Up": duplicates built-in' "$MT_E2E_DIR/conflicts.txt" || MISSING+=(built-in)
fi
if [[ $CONFLICT_STATUS == 2 && ${#MISSING[@]} == 0 ]]; then
  pass conflicts "validate e2e-conflicts.json → $(tail -1 "$MT_E2E_DIR/conflicts.txt")"
else
  fail conflicts "exit $CONFLICT_STATUS, missing: ${MISSING[*]}"
fi

# 22. Suppression: while the running app holds a claim (a simulated Volume Strip session played
# through the app's engine with --via-app, dry run), test scroll events are swallowed by the
# app's event tap; after the claim clears they pass again. Every test scroll carries the test
# marker and a watch-events --swallow probe drops whatever gets past the app, so none reaches
# an app (and each is a 1-pixel scroll anyway).
STATUS_FILE="$HOME/Library/Application Support/MagicTouch/status.json"
status_field() { jq -r "$1" "$STATUS_FILE" 2>/dev/null; }
# The --via-app cases need a Debug app (Release builds ignore magictouch://debug/… URLs).
release_app() { [[ "$(status_field '.process.debugBuild')" == false ]]; }
NEEDS_DEBUG="the running app is a Release build; --via-app needs a Debug app (make run, or make install INSTALL_CONFIG=Debug)"
if release_app; then
  skip suppression "$NEEDS_DEBUG"
elif ! "$MTCTL" probe running com.magictouch.app >/dev/null || [[ "$(status_field '.eventTap.state')" != running* ]]; then
  fail suppression "the Magic Touch app is not running with its event tap (make run): $(status_field '.eventTap.state')"
else
  SCROLL_BEFORE=$(status_field '.suppression.scroll // 0')
  LEAKED_BEFORE=$(status_field '.suppression.leaked')
  # Phase 1: during the claim.
  if start_probe --swallow; then
    "$MTCTL" simulate "2-finger slide up 10%" --zone "Right Edge" --hold 2500ms --config "$CONFIG" --via-app \
      >"$MT_E2E_DIR/via-app.txt" 2>&1 &
    SIM_PID=$!
    CLAIMED=0
    for _ in $(seq 1 60); do
      [[ "$(status_field '.eventTap.debugSimulation')" == claimed ]] && CLAIMED=1 && break
      sleep 0.1
    done
    [[ $CLAIMED == 1 ]] && "$MTCTL" probe scroll --count 5 --dy 1 >/dev/null
    wait "$SIM_PID"
    SIM_STATUS=$?
    stop_probe
    PHASE1_SEEN=$(probe_events | grep -c 'scrollWheel.*\[TEST\]')
  else
    stop_probe; CLAIMED=0; SIM_STATUS=1; PHASE1_SEEN=-1
  fi
  # Phase 2: the claim cleared.
  if start_probe --swallow; then
    "$MTCTL" probe scroll --count 5 --dy 2 >/dev/null
    stop_probe
    PHASE2_SEEN=$(probe_events | grep -c 'scrollWheel.*\[TEST\]')
  else
    stop_probe; PHASE2_SEEN=-1
  fi
  sleep 1.5  # the status file is written at most once a second
  SCROLL_AFTER=$(status_field '.suppression.scroll // 0')
  LEAKED_AFTER=$(status_field '.suppression.leaked')
  SWALLOWED=$((SCROLL_AFTER - SCROLL_BEFORE))
  if [[ $CLAIMED == 1 && $SIM_STATUS == 0 && $PHASE1_SEEN == 0 && $SWALLOWED -ge 5 && $PHASE2_SEEN == 5 \
    && "$LEAKED_AFTER" == "$LEAKED_BEFORE" ]]; then
    pass suppression "claimed (via app): app tap swallowed $SWALLOWED/5 test scrolls (probe saw 0); after clear probe saw $PHASE2_SEEN/5; leaked $LEAKED_BEFORE → $LEAKED_AFTER"
  else
    fail suppression "claimed=$CLAIMED sim=$SIM_STATUS phase1 seen=$PHASE1_SEEN swallowed=$SWALLOWED phase2 seen=$PHASE2_SEEN leaked $LEAKED_BEFORE → $LEAKED_AFTER; $(tr '\n' ' ' <"$MT_E2E_DIR/via-app.txt")"
  fi
fi

# ------------------------------------------------------------------------------- M5 cases

# 23–24. Per-app profiles: "Safari Close Tab" (profile Safari) fires with Safari frontmost and
# shadows the global "Close Tab"; with another app frontmost the global rule fires instead.
# Dry run: only the recognition matters here (close-tab above already checks the ⌘W).
"$MTCTL" simulate "3-finger swipe down" --zone "Top Edge" --frontmost com.apple.Safari --config "$CONFIG" --json \
  >"$MT_E2E_DIR/safari.json" 2>&1
SIM_OUT="$MT_E2E_DIR/safari.json"
SHADOW=$(grep '"event":"sessionEnded"' "$SIM_OUT" | jq -r '.notCandidates[] | select(.rule == "Close Tab") | .reason')
if [[ "$(action_rule)" == "Safari Close Tab" && "$(grep -c '"event":"action"' "$SIM_OUT")" == 1 ]]; then
  pass safari-profile "--frontmost com.apple.Safari → \"Safari Close Tab\" fired; \"Close Tab\": $SHADOW"
else
  fail safari-profile "rule=$(action_rule); $(tr '\n' ' ' <"$SIM_OUT" | cut -c1-300)"
fi
"$MTCTL" simulate "3-finger swipe down" --zone "Top Edge" --frontmost com.apple.TextEdit --config "$CONFIG" --json \
  >"$MT_E2E_DIR/textedit.json" 2>&1
SIM_OUT="$MT_E2E_DIR/textedit.json"
NOT_SAFARI=$(grep '"event":"sessionEnded"' "$SIM_OUT" \
  | jq -r '.notCandidates[] | select(.rule == "Safari Close Tab") | .reason')
SAFARI_FIRED=$(grep '"event":"action"' "$SIM_OUT" | jq -r '.rule' | grep -cx 'Safari Close Tab')
if [[ "$(action_rule)" == "Close Tab" && $SAFARI_FIRED == 0 && "$NOT_SAFARI" == "profile Safari not active" ]]; then
  pass safari-profile-other "--frontmost com.apple.TextEdit → \"Close Tab\" fired; \"Safari Close Tab\": $NOT_SAFARI"
else
  fail safari-profile-other "rule=$(action_rule) safari=[$NOT_SAFARI]"
fi

# 25. disableIn(apps): with the listed app frontmost no rule fires (exit 3).
"$MTCTL" simulate "3-finger tap" --frontmost com.example.e2e-game --config "$CONFIG" --json \
  >"$MT_E2E_DIR/disabled.json" 2>&1
DISABLED_STATUS=$?
REASON=$(grep '"event":"sessionEnded"' "$MT_E2E_DIR/disabled.json" \
  | jq -r '.notCandidates[] | select(.rule == "Middle Click") | .reason')
if [[ $DISABLED_STATUS == 3 && "$REASON" == "gestures disabled in com.example.e2e-game" ]]; then
  pass disable-in-apps "--frontmost com.example.e2e-game → nothing fired (exit 3); Middle Click: $REASON"
else
  fail disable-in-apps "exit $DISABLED_STATUS reason=[$REASON]"
fi

# 26. Pause through the URL scheme: `open magictouch://pause?minutes=1` → the status file shows
# paused and a gesture played through the app (--via-app) fires nothing; `resume` → it fires.
# The URL goes to the running copy (open -a), not to whichever copy Launch Services prefers.
# The pause state is restored at the end (cleanup resumes if the app was not paused before).
if release_app; then
  skip pause-url "$NEEDS_DEBUG"
elif ! "$MTCTL" probe running com.magictouch.app >/dev/null || [[ "$(status_field '.process.pid')" == "" ]]; then
  fail pause-url "the Magic Touch app is not running (make run)"
else
  APP_PATH=$(status_field '.process.bundlePath')
  PAUSED_BEFORE=$(status_field '.paused')
  [[ $PAUSED_BEFORE != true ]] && RESTORE_RESUME=1
  open -g -a "$APP_PATH" "magictouch://pause?minutes=1"
  for _ in $(seq 1 40); do [[ "$(status_field '.paused')" == true ]] && break; sleep 0.1; done
  PAUSED=$(status_field '.paused')
  UNTIL=$(status_field '.pausedUntil')
  "$MTCTL" simulate "3-finger tap" --config "$CONFIG" --via-app >"$MT_E2E_DIR/paused.txt" 2>&1
  PAUSED_SIM=$?
  open -g -a "$APP_PATH" "magictouch://resume"
  for _ in $(seq 1 40); do [[ "$(status_field '.paused')" == false ]] && break; sleep 0.1; done
  RESUMED=$(status_field '.paused')
  RESTORE_RESUME=""
  "$MTCTL" simulate "3-finger tap" --config "$CONFIG" --via-app >"$MT_E2E_DIR/resumed.txt" 2>&1
  RESUMED_SIM=$?
  if [[ $PAUSED_BEFORE == true ]]; then open -g -a "$APP_PATH" "magictouch://pause?minutes=1"; fi
  if [[ $PAUSED == true && $PAUSED_SIM == 3 && $RESUMED == false && $RESUMED_SIM == 0 ]]; then
    pass pause-url "paused until $UNTIL: via-app $(tail -1 "$MT_E2E_DIR/paused.txt") (exit 3); resume: $(tail -1 "$MT_E2E_DIR/resumed.txt")"
  else
    fail pause-url "paused=$PAUSED sim=$PAUSED_SIM resumed=$RESUMED sim=$RESUMED_SIM; $(tr '\n' ' ' <"$MT_E2E_DIR/paused.txt") | $(tr '\n' ' ' <"$MT_E2E_DIR/resumed.txt")"
  fi
fi

# 27. Per-app profiles inside the app: the same Safari rule fires through the app's engine.
if release_app; then
  skip safari-via-app "$NEEDS_DEBUG"
elif "$MTCTL" probe running com.magictouch.app >/dev/null; then
  "$MTCTL" simulate "3-finger swipe down" --zone "Top Edge" --frontmost com.apple.Safari --config "$CONFIG" --via-app \
    >"$MT_E2E_DIR/via-safari.txt" 2>&1
  if [[ $? == 0 ]] && grep -q 'finished: 1 event(s) (Safari Close Tab)' "$MT_E2E_DIR/via-safari.txt"; then
    pass safari-via-app "--via-app --frontmost com.apple.Safari → $(tail -1 "$MT_E2E_DIR/via-safari.txt")"
  else
    fail safari-via-app "$(tr '\n' ' ' <"$MT_E2E_DIR/via-safari.txt")"
  fi
else
  fail safari-via-app "the Magic Touch app is not running (make run)"
fi

# ------------------------------------------------------------------------------- M7 cases

# 28. 3-finger physical click → middle click (swallowed). simulate plays the press itself.
if start_probe --swallow; then
  simulate click-middle "3-finger click"
  stop_probe
  if action_ok && [[ "$(action_rule)" == "Click Middle" ]] && probe_events | grep -q 'otherMouseDown button=2' \
    && probe_events | grep -q 'otherMouseUp button=2'; then
    pass click-middle "3-finger click → $(probe_events | tr '\n' ',' | sed 's/,$//')"
  else
    fail click-middle "rule=$(action_rule) events=[$(probe_events | tr '\n' ',')]"
  fi
else
  stop_probe; fail click-middle "watch-events probe did not start"
fi

# 29. 2-finger double click in Top-Right Corner → shell marker file.
simulate double-click-marker "2-finger double click" --zone "Top-Right Corner"
if action_ok && [[ "$(action_rule)" == "Double Click Marker" && -f "$MT_E2E_DIR/double-click-marker" ]]; then
  pass double-click-marker "2-finger double click @Top-Right → $MT_E2E_DIR/double-click-marker exists"
else
  fail double-click-marker "$(action_line)"
fi

# 30. 1-finger long click in Bottom-Left Corner → AppleScript marker file.
simulate long-click-marker "1-finger long click" --zone "Bottom-Left Corner"
if action_ok && [[ "$(action_rule)" == "Long Click Marker" && -f "$MT_E2E_DIR/long-click-marker" ]]; then
  pass long-click-marker "1-finger long click @Bottom-Left → $MT_E2E_DIR/long-click-marker exists"
else
  fail long-click-marker "$(action_line)"
fi

# 31. Tap and click on the same fingers split: a 3-finger tap fires the tap rule, not the click
# rule (dry run).
"$MTCTL" simulate "3-finger tap" --config "$CONFIG" --json >"$MT_E2E_DIR/click-tap-split.json" 2>&1
SIM_OUT="$MT_E2E_DIR/click-tap-split.json"
CLICK_REASON=$(grep '"event":"failed"' "$SIM_OUT" | jq -r 'select(.rule == "Click Middle") | .code' | head -1)
if [[ "$(action_rule)" == "Middle Click" && "$(grep -c '"event":"action"' "$SIM_OUT")" == 1 \
  && "$CLICK_REASON" == notClicked ]]; then
  pass click-tap-split "3-finger tap → \"Middle Click\" fired; \"Click Middle\": $CLICK_REASON"
else
  fail click-tap-split "rule=$(action_rule) click=[$CLICK_REASON]"
fi

# 32. Negative: a click held past clickMaxDuration fires nothing (exit 3), dry run.
"$MTCTL" simulate "3-finger click" --press 700ms --config "$CONFIG" --json >"$MT_E2E_DIR/click-held.json" 2>&1
HELD_STATUS=$?
HELD_REASON=$(grep '"event":"failed"' "$MT_E2E_DIR/click-held.json" | jq -r 'select(.rule == "Click Middle") | .code' | head -1)
if [[ $HELD_STATUS == 3 && "$HELD_REASON" == tooSlow ]]; then
  pass no-fire-click-held "3-finger click held 700 ms → Click Middle failed: tooSlow, exit 3"
else
  fail no-fire-click-held "exit $HELD_STATUS reason=[$HELD_REASON]"
fi

# 33. Click suppression in the app: while the app's engine (via --via-app, dry run) holds a
# 3-finger session with a click rule armed, a test press (`probe click`, test marker) is
# swallowed by the app's event tap; after the session it passes again. A swallowing
# watch-events probe drops whatever gets past the app, so no click lands anywhere.
if release_app; then
  skip click-suppression "$NEEDS_DEBUG"
elif ! "$MTCTL" probe running com.magictouch.app >/dev/null || [[ "$(status_field '.eventTap.state')" != running* ]]; then
  fail click-suppression "the Magic Touch app is not running with its event tap (make run): $(status_field '.eventTap.state')"
else
  CLICKS_BEFORE=$(status_field '.suppression.clicks // 0')
  if start_probe --swallow; then
    "$MTCTL" simulate "3-finger click" --hold 2500ms --config "$CONFIG" --via-app \
      >"$MT_E2E_DIR/via-app-click.txt" 2>&1 &
    SIM_PID=$!
    ARMED=0
    for _ in $(seq 1 60); do
      [[ "$(status_field '.eventTap.debugSimulation')" == armed ]] && ARMED=1 && break
      sleep 0.1
    done
    [[ $ARMED == 1 ]] && "$MTCTL" probe click >/dev/null
    wait "$SIM_PID"
    SIM_STATUS=$?
    stop_probe
    PHASE1_SEEN=$(probe_events | grep -c 'MouseDown.*\[TEST\]')
  else
    stop_probe; ARMED=0; SIM_STATUS=1; PHASE1_SEEN=-1
  fi
  if start_probe --swallow; then
    "$MTCTL" probe click >/dev/null
    stop_probe
    PHASE2_SEEN=$(probe_events | grep -c 'MouseDown.*\[TEST\]')
  else
    stop_probe; PHASE2_SEEN=-1
  fi
  sleep 1.5  # the status file is written at most once a second
  CLICKS_AFTER=$(status_field '.suppression.clicks // 0')
  SWALLOWED=$((CLICKS_AFTER - CLICKS_BEFORE))
  if [[ $ARMED == 1 && $SIM_STATUS == 0 && $PHASE1_SEEN == 0 && $SWALLOWED -ge 2 && $PHASE2_SEEN == 1 ]]; then
    pass click-suppression "armed (via app): app tap swallowed the test press and release ($SWALLOWED); after the session the probe saw it"
  else
    fail click-suppression "armed=$ARMED sim=$SIM_STATUS phase1 seen=$PHASE1_SEEN swallowed=$SWALLOWED phase2 seen=$PHASE2_SEEN; $(tr '\n' ' ' <"$MT_E2E_DIR/via-app-click.txt")"
  fi
fi

echo
echo "# $PASSED passed, $FAILED failed$([[ $SKIPPED -gt 0 ]] && echo ", $SKIPPED skipped")"
if [[ $FAILED -gt 0 ]]; then
  echo "# failed: ${FAILURES[*]}"
  exit 1
fi
