# Magic Touch

**Custom trackpad gestures for macOS.** Define gestures by **finger count**, **zone** and **motion**, then attach them to any action.

- 3-finger tap → middle click
- 2 fingers sliding up or down along the right edge → volume
- 2 fingers swiping up on the left edge → launch an app
- 4-finger swipes → Mission Control, App Exposé, Spaces, or anything else you choose

Magic Touch is a menu-bar agent that reads your rules from a JSON config file and runs actions when you perform gestures. Edit the rules in the **rule editor** (menu bar ▸ **Edit Rules…**) or by hand in `config.json` — both at once if you like: the editor changes only the rules you touch and picks up your hand edits live. The `mtctl` command-line tool validates the config, simulates gestures, and explains why a gesture did or did not fire; the editor's **Test This Rule** does the same for one rule. A welcome window on first launch sets up permissions and the starter gestures, and **Settings** (⌘,) covers thresholds, feedback, trackpads, built-in gesture conflicts and diagnostics.

> Status: **1.0** (headless core) plus the complete Phase 2 GUI, unreleased: the rule editor (G1), the zone drawing tool (G2), and the welcome window, Profiles, Settings, Permissions, `.magictouch` import/export, full menus and the Gesture Cheat Sheet (G5). The full spec is in [`docs/SPEC.md`](docs/SPEC.md); user docs are in [`site/`](site/getting-started.md).

## Install

- From a release: download `MagicTouch-X.Y.Z-unsigned.dmg` from [GitHub Releases](https://github.com/neriat/magic-touch/releases) and drag Magic Touch to Applications. Releases are **not notarized** (there is no Apple Developer account), so macOS blocks the first launch:
  - Open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway** for Magic Touch, or
  - run `xattr -dr com.apple.quarantine "/Applications/Magic Touch.app"` in Terminal.
  - Then grant Accessibility when asked. Each update is signed ad hoc, so macOS asks for the Accessibility grant again after updating.
  - `mtctl` is attached to each release as `mtctl-X.Y.Z-arm64.tar.gz`; put it on your PATH (for example `~/.local/bin`).
- From source: `make bootstrap && make dev-cert && make install`. This builds a Release copy signed with a local identity (so the Accessibility grant survives reinstalls), installs it to `/Applications` and `mtctl` to `~/.local/bin`, then runs `mtctl doctor`. More in [`CONTRIBUTING.md`](CONTRIBUTING.md).

Requirements: macOS 26 or later on an Apple silicon Mac. Distributed outside the Mac App Store, because it uses the private MultitouchSupport framework.

License: MIT.
