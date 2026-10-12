#!/bin/bash
# Release build of Magic Touch.app (docs/10 §6): archive the Release configuration, export it,
# then verify the signature and the architecture.
#
# Usage: scripts/release.sh [--sign developer-id|dev|adhoc] [--version X.Y.Z] [--build N] [--out DIR]
#
# Signing (--sign, or MT_SIGN; default: developer-id when a "Developer ID Application" identity
# and MT_TEAM_ID are available, else adhoc):
#   developer-id  Developer ID Application + hardened runtime, exported with ExportOptions.plist
#                 (method developer-id). This is the only mode that can be notarized/distributed.
#   dev           the local "Magic Touch Dev" identity from `make dev-cert` (make install).
#   adhoc         ad hoc ("-"). NOT FOR DISTRIBUTION: Gatekeeper rejects it on other Macs and
#                 macOS forgets its Accessibility grant on every build.
# dev and adhoc builds turn the hardened runtime off: without a team ID, library validation
# would reject the embedded Sparkle.framework (docs/09 §1.2).
#
# Environment: MT_TEAM_ID (developer-id), MT_SPARKLE_PUBLIC_KEY (optional, the Sparkle EdDSA
# public key baked into Info.plist), MT_KEYCHAIN (optional keychain holding the identity).
#
# Output: $OUT/Magic Touch.app (default build/release), and $OUT/release.env with the version,
# build number and signing mode for the next scripts.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="build/release"
SIGN="${MT_SIGN:-}"
VERSION="${MT_VERSION:-}"
BUILD_NUMBER="${MT_BUILD_NUMBER:-}"
DEV_KEYCHAIN="$HOME/Library/Keychains/magictouch-dev.keychain-db"
DEV_KEYCHAIN_PASSWORD="magictouch-dev"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sign) SIGN="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --build) BUILD_NUMBER="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "release.sh: unknown argument $1" >&2; exit 1 ;;
  esac
done

has_developer_id() {
  security find-identity -v -p codesigning ${MT_KEYCHAIN:+"$MT_KEYCHAIN"} 2>/dev/null | grep -q "Developer ID Application"
}

if [[ -z "$SIGN" ]]; then
  if [[ -n "${MT_TEAM_ID:-}" ]] && has_developer_id; then SIGN=developer-id; else SIGN=adhoc; fi
fi

# The version defaults to MARKETING_VERSION in project.yml.
if [[ -z "$VERSION" ]]; then
  VERSION=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*\([0-9][0-9.]*\).*/\1/p' project.yml | head -1)
fi
[[ -z "$BUILD_NUMBER" ]] && BUILD_NUMBER=$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*\([0-9]*\).*/\1/p' project.yml | head -1)

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
ARCHIVE="$OUT/MagicTouch.xcarchive"
APP="$OUT/Magic Touch.app"
DERIVED="build/DerivedData-Release"
FLAGS=(MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER")
[[ -n "${MT_SPARKLE_PUBLIC_KEY:-}" ]] && FLAGS+=(MT_SPARKLE_PUBLIC_KEY="$MT_SPARKLE_PUBLIC_KEY")

case "$SIGN" in
  developer-id)
    : "${MT_TEAM_ID:?developer-id signing needs MT_TEAM_ID}"
    has_developer_id || { echo "release.sh: no \"Developer ID Application\" identity in the keychain" >&2; exit 1; }
    FLAGS+=(CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$MT_TEAM_ID" CODE_SIGN_IDENTITY="Developer ID Application"
      ENABLE_HARDENED_RUNTIME=YES "OTHER_CODE_SIGN_FLAGS=--timestamp${MT_KEYCHAIN:+ --keychain $MT_KEYCHAIN}")
    ;;
  dev)
    SHA=$(security find-certificate -c "Magic Touch Dev" -Z "$DEV_KEYCHAIN" 2>/dev/null | awk '/SHA-1/{print $3}')
    [[ -n "$SHA" ]] || { echo "release.sh: no \"Magic Touch Dev\" identity; run make dev-cert" >&2; exit 1; }
    security unlock-keychain -p "$DEV_KEYCHAIN_PASSWORD" "$DEV_KEYCHAIN"
    FLAGS+=(CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY="$SHA" ENABLE_HARDENED_RUNTIME=NO
      "OTHER_CODE_SIGN_FLAGS=--keychain $DEV_KEYCHAIN")
    ;;
  adhoc)
    FLAGS+=(CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO)
    ;;
  *) echo "release.sh: --sign must be developer-id, dev or adhoc" >&2; exit 1 ;;
esac

echo "==> Magic Touch $VERSION ($BUILD_NUMBER), signing: $SIGN"
if [[ $SIGN == adhoc ]]; then
  echo "    ⚠ ad-hoc signed: NOT FOR DISTRIBUTION (Gatekeeper rejects it; Accessibility resets on every build)"
fi

xcodegen generate --use-cache --quiet
mkdir -p "MagicTouch.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
cp Config/Package.resolved "MagicTouch.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

rm -rf "$ARCHIVE" "$APP"
echo "==> Archiving"
xcodebuild archive -project MagicTouch.xcodeproj -scheme MagicTouch -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" -archivePath "$ARCHIVE" \
  "${FLAGS[@]}" -quiet

echo "==> Exporting"
if [[ $SIGN == developer-id ]]; then
  OPTIONS="$OUT/ExportOptions.plist"
  sed "s/__TEAM_ID__/$MT_TEAM_ID/" Config/ExportOptions.plist >"$OPTIONS"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -exportPath "$OUT/export" -quiet
  ditto "$OUT/export/Magic Touch.app" "$APP"
  rm -rf "$OUT/export"
else
  # No export step for local identities: the archive's app is already signed.
  ditto "$ARCHIVE/Products/Applications/Magic Touch.app" "$APP"
fi

echo "==> Verifying"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | grep -v -e "^--prepared" -e "^--validated" | sed "s|^$OUT/|    |"
codesign -dvv "$APP" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Format|CodeDirectory)" | sed 's/^/    /'
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Magic Touch")
echo "    lipo -archs: $ARCHS"
if [[ "$ARCHS" != "arm64" ]]; then
  echo "release.sh: expected exactly arm64, got \"$ARCHS\"" >&2
  exit 1
fi
SHORT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[[ "$SHORT" == "$VERSION" ]] || { echo "release.sh: Info.plist says $SHORT, expected $VERSION" >&2; exit 1; }
if [[ $SIGN == developer-id ]]; then
  codesign -dvv "$APP" 2>&1 | grep -q "flags=0x10000(runtime)" || { echo "release.sh: hardened runtime is off" >&2; exit 1; }
  # Before notarization Gatekeeper says "Unnotarized Developer ID"; notarize.sh checks again.
  spctl -a -t exec -vv "$APP" 2>&1 | sed 's/^/    spctl: /' || true
fi

cat >"$OUT/release.env" <<EOF
VERSION=$VERSION
BUILD_NUMBER=$BUILD_NUMBER
SIGN=$SIGN
APP="$APP"
EOF
echo "==> $APP"
