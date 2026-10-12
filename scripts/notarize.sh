#!/bin/bash
# Notarizes and staples a Developer ID signed DMG (docs/10 §6 steps 5–6).
#
# Usage: scripts/notarize.sh path/to/MagicTouch-X.Y.Z.dmg [--require]
#
# Credentials, first match wins:
#   1. An App Store Connect API key: APPSTORE_API_KEY_ID, APPSTORE_API_ISSUER_ID and either
#      APPSTORE_API_KEY_P8 (the .p8 file's contents) or APPSTORE_API_KEY_PATH (its path).
#   2. A notarytool keychain profile named by MT_NOTARY_PROFILE (for example MT_NOTARY, created
#      with `xcrun notarytool store-credentials MT_NOTARY`).
# Without credentials the script prints a notice and exits 0, unless --require is given.
set -euo pipefail

DMG="${1:-}"
REQUIRE=0
[[ "${2:-}" == "--require" ]] && REQUIRE=1
[[ -n "$DMG" && -f "$DMG" ]] || { echo "usage: scripts/notarize.sh path/to/dmg [--require]" >&2; exit 1; }

skip() {
  echo "::notice::notarize.sh: $1 — skipping notarization"
  [[ $REQUIRE == 1 ]] && exit 1
  exit 0
}

AUTH=()
KEY_FILE=""
cleanup() { [[ -n "$KEY_FILE" ]] && rm -f "$KEY_FILE"; return 0; }
trap cleanup EXIT
if [[ -n "${APPSTORE_API_KEY_ID:-}" && -n "${APPSTORE_API_ISSUER_ID:-}" ]]; then
  if [[ -n "${APPSTORE_API_KEY_P8:-}" ]]; then
    KEY_FILE=$(mktemp "${TMPDIR:-/tmp}/AuthKey.XXXXXX")
    printf '%s\n' "$APPSTORE_API_KEY_P8" >"$KEY_FILE"
  elif [[ -n "${APPSTORE_API_KEY_PATH:-}" ]]; then
    KEY_FILE=""
    AUTH=(--key "$APPSTORE_API_KEY_PATH")
  else
    skip "APPSTORE_API_KEY_P8 / APPSTORE_API_KEY_PATH is not set"
  fi
  [[ -n "$KEY_FILE" ]] && AUTH=(--key "$KEY_FILE")
  AUTH+=(--key-id "$APPSTORE_API_KEY_ID" --issuer "$APPSTORE_API_ISSUER_ID")
elif [[ -n "${MT_NOTARY_PROFILE:-}" ]]; then
  AUTH=(--keychain-profile "$MT_NOTARY_PROFILE")
else
  skip "no App Store Connect API key (APPSTORE_API_KEY_ID, APPSTORE_API_ISSUER_ID, APPSTORE_API_KEY_P8) or MT_NOTARY_PROFILE"
fi

if ! codesign -dvv "$DMG" 2>&1 | grep -q "^Authority=Developer ID Application"; then
  echo "notarize.sh: $DMG is not signed with Developer ID; only Developer ID builds can be notarized" >&2
  exit 1
fi

echo "==> Submitting $DMG to the notary service"
RESULT=$(xcrun notarytool submit "$DMG" "${AUTH[@]}" --wait --timeout 30m --output-format json)
echo "$RESULT"
STATUS=$(plutil -extract status raw - <<<"$RESULT" 2>/dev/null || echo unknown)
ID=$(plutil -extract id raw - <<<"$RESULT" 2>/dev/null || echo "")
if [[ "$STATUS" != "Accepted" ]]; then
  echo "notarize.sh: notarization finished with status $STATUS" >&2
  [[ -n "$ID" ]] && xcrun notarytool log "$ID" "${AUTH[@]}" >&2 || true
  exit 1
fi

echo "==> Stapling"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"
# `shasum -c` format (hash, two spaces, file name), so users can verify next to the download.
(cd "$(dirname "$DMG")" && shasum -a 256 "$(basename "$DMG")") >"$DMG.sha256"
echo "    sha256 $(cut -d' ' -f1 "$DMG.sha256")"
