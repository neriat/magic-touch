# Magic Touch

**Custom trackpad gestures for macOS.** Define gestures by **finger count**, **zone** and **motion**, then attach them to any action.

- 3-finger tap → middle click
- 2 fingers sliding up or down along the right edge → volume
- 2 fingers swiping up on the left edge → launch an app
- 4-finger swipes → Mission Control, App Exposé, Spaces, or anything else you choose

v1.0 is a **headless gesture engine**: a menu-bar agent that reads your rules from a JSON config file and runs actions when you perform gestures. The `mtctl` command-line tool validates the config, simulates gestures, and explains why a gesture did or did not fire. A graphical rule editor comes later.

> Status: **1.0** (headless). The full spec is in [`docs/SPEC.md`](docs/SPEC.md); user docs are in [`site/`](site/getting-started.md).

## Install

- From a release: download `MagicTouch-X.Y.Z.dmg` from GitHub Releases, or `brew install --cask neriat/tap/magic-touch` (once releases are published; see [docs/10 §10](docs/10-build-release.md#10-one-time-setup-for-real-releases)).
- From source: `make bootstrap && make dev-cert && make install`. This builds a Release copy signed with a local identity (so the Accessibility grant survives reinstalls), installs it to `/Applications` and `mtctl` to `~/.local/bin`, then runs `mtctl doctor`. More in [`CONTRIBUTING.md`](CONTRIBUTING.md).

Requirements: macOS 26 or later on an Apple silicon Mac. Distributed outside the Mac App Store, because it uses the private MultitouchSupport framework.

License: MIT.
