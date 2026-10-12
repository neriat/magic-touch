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
FAILURES=()

pass() { PASSED=$((PASSED + 1)); printf 'PASS  %-20s %s\n' "$1" "$2"; }
fail() { FAILED=$((FAILED + 1)); FAILURES+=("$1"); printf 'FAIL  %-20s %s\n' "$1" "$2"; }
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

echo
echo "# $PASSED passed, $FAILED failed"
if [[ $FAILED -gt 0 ]]; then
  echo "# failed: ${FAILURES[*]}"
  exit 1
fi
