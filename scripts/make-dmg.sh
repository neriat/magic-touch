#!/bin/bash
# Packages the release app into a DMG with create-dmg (docs/10 §6 step 4): a "Drag to
# Applications" window with a background, then signs the DMG with Developer ID when the app is
# Developer ID signed.
#
# Usage: scripts/make-dmg.sh [--app PATH] [--version X.Y.Z] [--out DIR] [--identity NAME]
#   Defaults come from build/release/release.env (written by scripts/release.sh).
#
# Output: $OUT/MagicTouch-X.Y.Z.dmg for Developer ID builds. Ad-hoc and dev builds produce
# $OUT/MagicTouch-X.Y.Z-unsigned.dmg, which is NOT FOR DISTRIBUTION.
#
# Window layout: create-dmg arranges the window through Finder (AppleScript). That needs the
# terminal's Automation permission for Finder, so locally it is skipped unless MT_DMG_LAYOUT=1;
# CI (CI=true) always lays the window out and falls back to no layout if Finder times out.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="build/release"
APP=""
VERSION=""
IDENTITY="${MT_DMG_IDENTITY:-}"
SIGN=""

ENV_FILE="build/release/release.env"
if [[ -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app) APP="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --identity) IDENTITY="$2"; shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "make-dmg.sh: unknown argument $1" >&2; exit 1 ;;
  esac
done

[[ -n "$APP" && -d "$APP" ]] || { echo "make-dmg.sh: no app (run scripts/release.sh first, or pass --app)" >&2; exit 1; }
[[ -n "$VERSION" ]] || VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
command -v create-dmg >/dev/null || { echo "make-dmg.sh: create-dmg is missing (brew install create-dmg)" >&2; exit 1; }

AUTHORITY=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)
if [[ "$AUTHORITY" == Developer\ ID\ Application* ]]; then
  DMG="$OUT/MagicTouch-$VERSION.dmg"
  [[ -z "$IDENTITY" ]] && IDENTITY="$AUTHORITY"
else
  DMG="$OUT/MagicTouch-$VERSION-unsigned.dmg"
  IDENTITY=""
  echo "    ⚠ the app is signed by \"${AUTHORITY:-ad hoc}\", not Developer ID: this DMG is NOT FOR DISTRIBUTION"
fi

mkdir -p "$OUT"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/magictouch-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Magic Touch.app"
rm -f "$DMG"

ARGS=(--volname "Magic Touch" --background scripts/dmg/background.tiff --window-pos 200 120
  --window-size 640 400 --icon-size 112 --icon "Magic Touch.app" 170 190 --hide-extension "Magic Touch.app"
  --app-drop-link 470 190 --hdiutil-quiet)
[[ -n "$IDENTITY" ]] && ARGS+=(--codesign "$IDENTITY")

echo "==> Creating $DMG"
if [[ "${CI:-}" == "true" || "${MT_DMG_LAYOUT:-}" == "1" ]]; then
  if ! create-dmg "${ARGS[@]}" "$DMG" "$STAGE" >"$STAGE.log" 2>&1; then
    echo "    Finder layout failed; retrying without it"
    tail -5 "$STAGE.log" | sed 's/^/    /'
    rm -f "$DMG" "$OUT"/rw.*.dmg
    create-dmg "${ARGS[@]}" --skip-jenkins "$DMG" "$STAGE" >"$STAGE.log" 2>&1 || { cat "$STAGE.log"; exit 1; }
  fi
else
  create-dmg "${ARGS[@]}" --skip-jenkins "$DMG" "$STAGE" >"$STAGE.log" 2>&1 || { cat "$STAGE.log"; exit 1; }
fi
rm -f "$STAGE.log"

echo "==> Verifying"
hdiutil verify "$DMG" 2>&1 | tail -1 | sed 's/^/    /'
if [[ -n "$IDENTITY" ]]; then
  codesign --verify --verbose=2 "$DMG" 2>&1 | sed 's/^/    /'
fi
# `shasum -c` format (hash, two spaces, file name), so users can verify next to the download.
(cd "$(dirname "$DMG")" && shasum -a 256 "$(basename "$DMG")") >"$DMG.sha256"
echo "    sha256 $(cut -d' ' -f1 "$DMG.sha256")"
echo "==> $DMG"
