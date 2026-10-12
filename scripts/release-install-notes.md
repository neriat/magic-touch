## Install

Requires **macOS 26 or later on an Apple silicon Mac**.

1. Download **`MagicTouch-@VERSION@-unsigned.dmg`** below, open it, and drag **Magic Touch** to Applications.
2. This build is **not notarized** (no Apple Developer account), so macOS blocks the first launch. Either:
   - open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway**, or
   - run `xattr -dr com.apple.quarantine "/Applications/Magic Touch.app"` in Terminal.
3. Grant **Accessibility** when asked (System Settings ▸ Privacy & Security ▸ Accessibility). Builds are signed ad hoc, so macOS asks again after each update.
4. Optional CLI: download **`mtctl-@VERSION@-arm64.tar.gz`**, then `tar -xzf mtctl-@VERSION@-arm64.tar.gz -C ~/.local/bin` (any folder on your PATH) and run `mtctl doctor`.

Your gestures live in `~/Library/Application Support/MagicTouch/config.json` — edit them in **Edit Rules…** from the menu bar, or by hand (`mtctl validate` checks the file).

Verify a download with `shasum -a 256 -c <file>.sha256` in the folder that holds both files.

---

