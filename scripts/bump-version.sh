#!/bin/bash
# Sets the version everywhere it lives (docs/10 §5):
#   - project.yml        MARKETING_VERSION (the app's CFBundleShortVersionString)
#   - MTCtl.swift        mtctl's version
#   - CHANGELOG.md       with --changelog: the [Unreleased] notes become [X.Y.Z] - today, and
#                        an empty [Unreleased] section stays on top
#
# Usage: scripts/bump-version.sh X.Y.Z [--changelog]
# Then commit, and tag vX.Y.Z when the release secrets exist (release.yml runs on the tag).
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: scripts/bump-version.sh X.Y.Z [--changelog]" >&2; exit 1; }

sed -i '' -E "s/^([[:space:]]*MARKETING_VERSION:[[:space:]]*)[0-9][0-9.]*/\1$VERSION/" project.yml
sed -i '' -E "s/(public static let version = )\"[^\"]*\"/\1\"$VERSION\"/" \
  Packages/MagicTouchKit/Sources/MTCtlCore/MTCtl.swift

if [[ "${2:-}" == "--changelog" ]]; then
  if grep -q "^## \[$VERSION\]" CHANGELOG.md; then
    echo "CHANGELOG.md already has [$VERSION]"
  else
    TODAY=$(date +%Y-%m-%d)
    awk -v v="$VERSION" -v d="$TODAY" '
      !done && /^## \[Unreleased\]/ { print; print ""; print "## [" v "] - " d; done = 1; next }
      { print }' CHANGELOG.md >CHANGELOG.md.tmp
    mv CHANGELOG.md.tmp CHANGELOG.md
  fi
fi

grep -n "MARKETING_VERSION" project.yml
grep -n "static let version" Packages/MagicTouchKit/Sources/MTCtlCore/MTCtl.swift
echo "Version set to $VERSION."
