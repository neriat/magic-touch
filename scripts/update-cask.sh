#!/bin/bash
# Updates the Homebrew cask in the tap (docs/10 §7 step 5, §8): renders Casks/magic-touch.rb
# with the new version and SHA-256 and pushes it to neriat/homebrew-tap.
#
# Usage: scripts/update-cask.sh VERSION SHA256 [--print]
#   --print   only print the rendered cask (no token needed)
#
# Environment: HOMEBREW_TAP_TOKEN (a token with contents:write on the tap repo),
#   MT_TAP_REPO (default neriat/homebrew-tap).
# Without the token, or when the tap repo doesn't exist yet, it prints a notice and exits 0.
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="${1:-}"
SHA="${2:-}"
MODE="${3:-}"
TAP="${MT_TAP_REPO:-neriat/homebrew-tap}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$SHA" =~ ^[0-9a-f]{64}$ ]] || {
  echo "usage: scripts/update-cask.sh X.Y.Z SHA256 [--print]" >&2
  exit 1
}

render() {
  sed -e "s/^  version \".*\"/  version \"$VERSION\"/" \
    -e "s/^  sha256 .*/  sha256 \"$SHA\"/" Casks/magic-touch.rb
}

if [[ "$MODE" == "--print" ]]; then
  render
  exit 0
fi

notice() { echo "::notice::update-cask.sh: $1 — the cask was not updated"; exit 0; }
[[ -n "${HOMEBREW_TAP_TOKEN:-}" ]] || notice "HOMEBREW_TAP_TOKEN is not set"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/magictouch-tap.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
URL="https://x-access-token:${HOMEBREW_TAP_TOKEN}@github.com/${TAP}.git"
if ! git clone --quiet --depth 1 "$URL" "$WORK/tap" 2>/dev/null; then
  notice "could not clone $TAP (does the repo exist, and can the token write to it?)"
fi
mkdir -p "$WORK/tap/Casks"
render >"$WORK/tap/Casks/magic-touch.rb"
cd "$WORK/tap"
if git diff --quiet -- Casks/magic-touch.rb && git ls-files --error-unmatch Casks/magic-touch.rb >/dev/null 2>&1; then
  echo "update-cask.sh: the cask is already at $VERSION"
  exit 0
fi
git add Casks/magic-touch.rb
git -c user.name="magic-touch-release" -c user.email="magic-touch-release@users.noreply.github.com" \
  commit --quiet -m "magic-touch $VERSION"
git push --quiet origin HEAD
echo "update-cask.sh: pushed magic-touch $VERSION to $TAP"
