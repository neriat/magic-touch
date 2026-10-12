---
title: FAQ
---

# FAQ

## Permissions

### Which permissions does Magic Touch need?

| Permission | Why | Needed when |
|---|---|---|
| **Accessibility** | post clicks and keys, move windows, and swallow the scroll/click events of gestures it claims (event tap) | always |
| **Input Monitoring** | a listen-only keyboard tap that ignores gestures right after you type | only if `settings.ignoreAfterTypingMs` > 0 |
| **Automation** (Apple Events) | run AppleScript actions; macOS asks per target app the first time | only for AppleScript actions |

Reading the trackpad itself needs no permission. Magic Touch is not sandboxed and never edits
the permission database.

### Gestures are recognized but nothing happens

Check the menu: a warning triangle on the icon and an **Issues** submenu mean something needs
attention, usually Accessibility. Then run `mtctl doctor`. Also check that **Dry Run** is off
and the app is not paused.

### I granted Accessibility, but macOS keeps asking again

macOS ties the grant to the app's code signature. Release builds are signed with a stable
Developer ID, so the grant survives updates. Builds you make yourself without a stable identity
are signed **ad hoc**: every rebuild has a new signature and macOS forgets the grant. Build with
`make install` after `make dev-cert` (a local signing identity), or sign with your Apple
Development certificate. `mtctl doctor` warns about ad-hoc builds.

To start over, remove the stale entry and grant again:

```sh
tccutil reset Accessibility com.magictouch.app
```

### `mtctl --execute` says the terminal lacks Accessibility

macOS attributes events posted by `mtctl` to the app that runs it: Terminal, iTerm, VS Code
and so on. That app needs its own Accessibility grant (granting Magic Touch does not cover it).
`mtctl doctor` names the app; `mtctl doctor --fix` walks through both grants.

## Conflicts with built-in gestures

### My rule clashes with a macOS gesture

macOS keeps running its own trackpad gestures (Look Up, Mission Control, swipe between
spaces or pages, Notification Center, Launchpad, smart zoom…). If a rule uses the same finger
count and motion, both fire. `mtctl validate` and `mtctl doctor` read your current trackpad
settings and list every overlap:

```
⚠ rules[0] "Middle Click": duplicates built-in "Look up (tap with three fingers)". Turn it off in System Settings ▸ Trackpad ▸ Point & Click
```

Fix it by turning the built-in gesture off in **System Settings ▸ Trackpad** (Magic Touch never
changes those settings itself), or by changing the finger count, adding a zone, or moving the
rule to a per-app profile.

### Does Magic Touch block scrolling, zooming or clicks for its gestures?

Yes, for gestures it claims. An event tap swallows the system scroll (including momentum),
pinch/rotate gesture events and, when tap to click is on, the click a 1- or 2-finger tap rule
would otherwise make, so a 2-finger slide in a zone changes the volume without also scrolling
the page. Gestures no rule claims pass through untouched. `mtctl doctor` shows the event tap
state and counts any events that leaked through. Swipes and gestures handled by the Dock
(Mission Control, Spaces) cannot be swallowed; turn those off in System Settings instead.

### A 3-finger rule doesn't work at all

If **Three-finger drag** (Accessibility ▸ Pointer Control ▸ Trackpad Options) is on, macOS
turns 3-finger movement into drags. `mtctl validate` reports it.

## Launch at Login

Use **Launch at Login** in the menu. Magic Touch registers itself with macOS; if macOS asks for
approval, the menu offers **Approve Launch at Login in System Settings…**
(**General ▸ Login Items**). `mtctl doctor` shows the state: on, off, waiting for approval, or
unavailable. Unavailable means the app runs from the disk image or from a translocated copy:
move it to `/Applications` and open it from there.

## Updates

The app checks for updates automatically with Sparkle once a day (turn that off with
`defaults write com.magictouch.app SUEnableAutomaticChecks -bool false`) and offers
**Check for Updates…** in the menu. Copies you build yourself (`make install`) carry no update
key, so they don't update themselves; run `make install` again instead. Updates are signed with an
EdDSA key and the app is notarized by Apple. If you installed with Homebrew, `brew upgrade`
works too. The update feed is
[`appcast.xml`](https://neriat.github.io/magic-touch/appcast.xml). Sparkle sends no system
profile.

## Pausing and scripting

`magictouch://toggle`, `magictouch://pause?minutes=30`, `magictouch://resume` and
`magictouch://reload` control the running app from Shortcuts, scripts or `open`. Only one copy
of the app runs at a time.

## Where are my files?

| File | Path |
|---|---|
| Config | `~/Library/Application Support/MagicTouch/config.json` |
| Config backups | next to the config |
| App status (for `mtctl`) | `~/Library/Application Support/MagicTouch/status.json` |
| Activity log | `~/Library/Logs/MagicTouch/magictouch.log` |
| Preferences | `~/Library/Preferences/com.magictouch.app.plist` |

### My trackpad lost its system gestures (Mission Control, Spaces, pinch zoom)

If pointing and scrolling still work but the system's multi-finger gestures stopped on one
trackpad, an older Magic Touch build (before 1.0.1, including its `mtctl` tool) could have caused
it: it stopped the trackpad when it finished listening. Restart the Mac (or put it to sleep and
wake it) to restore the gestures, and update Magic Touch. Version 1.0.1 and later never stop a
trackpad; they only register and unregister their frame callback.

## Reporting a bug

Run `mtctl doctor --export ~/Desktop/magictouch-diagnostics.zip` and, if a gesture misbehaves,
record it with `mtctl dump --record gesture.mtrec --duration 10`. Attach both to a
[GitHub issue](https://github.com/neriat/magic-touch/issues/new/choose).

## Uninstall

Quit Magic Touch, turn off Launch at Login if you enabled it, and delete
`/Applications/Magic Touch.app`. To remove your settings too:

```sh
rm -rf ~/Library/Application\ Support/MagicTouch ~/Library/Logs/MagicTouch
defaults delete com.magictouch.app
tccutil reset Accessibility com.magictouch.app
```

With Homebrew, `brew uninstall --zap --cask magic-touch` does the same.
