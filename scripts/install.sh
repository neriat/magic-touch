#!/bin/bash
# Builds Magic Touch and installs it on this Mac (`make install`):
#   1. builds the app (Release by default) signed with the local "Magic Touch Dev" identity from
#      `make dev-cert` — the same identity as earlier installs, so the Accessibility grant
#      carries over — or ad hoc when there is none (macOS then forgets the grant),
#   2. builds mtctl (release),
#   3. quits the running app, installs /Applications/Magic Touch.app and ~/.local/bin/mtctl,
#   4. relaunches the app and runs `mtctl doctor --quick`.
#
# Usage: scripts/install.sh [--config Release|Debug] [--sign dev|adhoc]
#   Debug builds keep the magictouch://debug/… routes that `mtctl simulate --via-app` and the
#   e2e suppression case need.
# Environment: MT_INSTALL_DIR (default /Applications), MT_BIN_DIR (default ~/.local/bin).
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-Release}"
SIGN="${MT_INSTALL_SIGN:-}"
INSTALL_DIR="${MT_INSTALL_DIR:-/Applications}"
BIN_DIR="${MT_BIN_DIR:-$HOME/.local/bin}"
BUNDLE_ID="com.magictouch.app"
DEV_KEYCHAIN="$HOME/Library/Keychains/magictouch-dev.keychain-db"
STATUS_FILE="$HOME/Library/Application Support/MagicTouch/status.json"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config) CONFIG="$2"; shift 2 ;;
    --sign) SIGN="$2"; shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "install.sh: unknown argument $1" >&2; exit 1 ;;
  esac
done
[[ "$CONFIG" == Release || "$CONFIG" == Debug ]] || { echo "install.sh: --config must be Release or Debug" >&2; exit 1; }

if [[ -z "$SIGN" ]]; then
  if security find-certificate -c "Magic Touch Dev" "$DEV_KEYCHAIN" >/dev/null 2>&1; then SIGN=dev; else SIGN=adhoc; fi
fi
if [[ $SIGN == adhoc ]]; then
  echo "⚠ No \"Magic Touch Dev\" identity (make dev-cert): installing an ad-hoc build."
  echo "  macOS will forget its Accessibility grant on every install. Run make dev-cert once to avoid that."
fi

echo "==> Building Magic Touch ($CONFIG, signing: $SIGN)"
if [[ $CONFIG == Release ]]; then
  scripts/release.sh --sign "$SIGN" --out build/install
  APP="build/install/Magic Touch.app"
else
  make build CONFIG=Debug SIGN="$SIGN" >/dev/null
  APP="build/DerivedData/Build/Products/Debug/Magic Touch.app"
fi

echo "==> Building mtctl (release)"
swift build --package-path Packages/MagicTouchKit -c release --product mtctl --quiet
MTCTL_BUILT="Packages/MagicTouchKit/.build/release/mtctl"

echo "==> Quitting the running app"
"$MTCTL_BUILT" probe quit "$BUNDLE_ID" || "$MTCTL_BUILT" probe quit "$BUNDLE_ID" --force

echo "==> Installing $INSTALL_DIR/Magic Touch.app"
TARGET="$INSTALL_DIR/Magic Touch.app"
STAGED="$INSTALL_DIR/.Magic Touch.app.installing"
rm -rf "$STAGED"
ditto "$APP" "$STAGED"
rm -rf "$TARGET"
mv "$STAGED" "$TARGET"
codesign --verify --deep --strict "$TARGET"
echo "    $(codesign -dvv "$TARGET" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true) · version $(
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET/Contents/Info.plist")"

echo "==> Installing $BIN_DIR/mtctl"
mkdir -p "$BIN_DIR"
install -m 0755 "$MTCTL_BUILT" "$BIN_DIR/mtctl"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "    $BIN_DIR is not on your PATH. Add it, for example:"
     echo "      echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" ;;
esac

echo "==> Launching"
LAUNCHED_AT=$(date +%s)
open -g "$TARGET"
# Wait for the new process to write its status file.
for _ in $(seq 1 60); do
  if [[ -f "$STATUS_FILE" ]] && [[ $(stat -f %m "$STATUS_FILE") -ge $LAUNCHED_AT ]] \
    && [[ "$(plutil -extract process.bundlePath raw -o - "$STATUS_FILE" 2>/dev/null)" == "$TARGET" ]]; then
    break
  fi
  sleep 0.5
done
sleep 1

echo "==> mtctl doctor --quick"
"$BIN_DIR/mtctl" doctor --quick || true
