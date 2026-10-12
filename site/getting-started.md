---
title: Getting started
---

# Getting started

## 1. Install

Install with Homebrew:

```sh
brew install --cask neriat/tap/magic-touch
```

or download the DMG from the
[latest release](https://github.com/neriat/magic-touch/releases/latest) and drag
**Magic Touch** to **Applications**. Run it from `/Applications`: Launch at Login and updates
expect it there.

## 2. First launch

Open Magic Touch. It lives in the menu bar (look for the hand icon) and has no Dock icon
except while one of its windows is open. On first launch it writes the **Starter Pack** to
`~/Library/Application Support/MagicTouch/config.json` and opens the **Welcome** window, which
walks you through:

1. **Accessibility** (below); the page notices the grant by itself,
2. **Input Monitoring** (optional, for ignoring gestures while you type),
3. the **built-in trackpad gestures** that collide with Starter Pack rules,
4. a **Starter Pack checklist**: rules that collide with a built-in gesture start unchecked,
5. "Try it": tap with three fingers and watch it fire.

Help ▸ Show Onboarding opens it again later. **Settings** (⌘, or the menu bar ▸ Settings…)
has the rest: thresholds, HUD and haptics, trackpads, permissions and diagnostics; **Edit
Rules…** opens the rule editor, with Zones and Profiles.

## 3. Grant Accessibility

Magic Touch posts clicks and keys and swallows the scroll and click events of gestures it
claims, so it needs Accessibility:

1. In the Welcome window click **Allow Access…**; when macOS asks, choose **Open System Settings**.
2. In **Privacy & Security ▸ Accessibility**, turn on **Magic Touch**.

Until then the menu-bar icon shows a warning triangle and the **Issues** menu has a shortcut to
the right settings pane. If you use the `mtctl` tool, `mtctl doctor --fix` walks through the
grant step by step. **Input Monitoring** is only needed if you set
`settings.ignoreAfterTypingMs` above 0.

## 4. Try the Starter Pack

The Starter Pack turns on two rules:

| Rule | Gesture | Action |
|---|---|---|
| Middle Click | 3-finger tap | middle mouse click |
| Volume Strip | 2-finger slide up/down on the right edge | volume up/down |

and adds disabled examples you can switch on: Brightness Strip (left edge), Launch Terminal,
Mission Control, App Exposé, Next/Previous Space, Close Tab, Back and Forward (tip-taps).

Tap with three fingers: the menu-bar icon flashes and a small HUD confirms the gesture. The
menu's **Recent** submenu lists the last gestures and **Show Log** opens the activity log
(`~/Library/Logs/MagicTouch/magictouch.log`).

## 5. Edit config.json

Choose **Open Config** in the menu (⌘O), edit, and save. Magic Touch **reloads it live**,
within about 200 ms. If the file is invalid, the app keeps the last valid config, shows a
warning in the menu and logs the error with its JSON path; nothing breaks.

A rule has a name, a trigger and an action. For example, a 4-finger swipe down in Safari that
reopens the last closed tab:

```json
{
  "$schema": "https://neriat.github.io/magic-touch/schema/v1.json",
  "schemaVersion": 1,
  "profiles": [
    { "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } }
  ],
  "rules": [
    {
      "name": "Reopen Tab",
      "profile": "Safari",
      "trigger": { "fingers": 4, "gesture": { "type": "swipe", "direction": "down" } },
      "action": { "type": "keyShortcut", "keys": "cmd+shift+t" }
    }
  ]
}
```

Everything except `schemaVersion` is optional, and IDs are optional too: rules, zones and
profiles are referenced by name. Zones can be custom rectangles (origin at the bottom-left of
the pad) or presets such as `"Right Edge"` or `"topLeft"`. The
[configuration reference](config-reference.html) lists every key, and the repository's
[`config.example.jsonc`](https://github.com/neriat/magic-touch/blob/main/config.example.jsonc)
shows every gesture and action with comments.

Use **Dry Run** in the menu to recognize and log gestures without running their actions while
you experiment.

## 6. Install mtctl (optional)

`mtctl` checks and simulates your config from the terminal. Build it from the repository and
put it on your `PATH`:

```sh
git clone https://github.com/neriat/magic-touch && cd magic-touch
make install                       # installs the app and ~/.local/bin/mtctl
export PATH="$HOME/.local/bin:$PATH"   # add this line to ~/.zshrc
```

Then:

```sh
mtctl validate                     # check config.json, including conflicts with built-in gestures
mtctl simulate "3-finger tap"      # what would fire, without touching the trackpad
mtctl listen                       # watch live gestures and why rules did or didn't fire
mtctl doctor                       # permissions, devices, config and app status
```

Posting events from `mtctl` (`--execute`) needs Accessibility for your **terminal app** too.
See the [`mtctl` reference](mtctl.html).

## 7. Menu bar

| Item | Does |
|---|---|
| Enabled (⌘E) | turn all gestures on or off |
| Pause | pause for 15 minutes, 1 hour or until tomorrow |
| Dry Run | recognize and log gestures, but run no actions |
| Recent | the last five gestures; Show Log… |
| ⚠ Issues | problems with a one-click fix (permissions, config errors) |
| Open Config (⌘O) / Reveal Config in Finder / Reload Config (⌘R) | the config file |
| Show Log (⌘L) | the activity log in Console |
| Launch at Login | start with your Mac |
| Check for Updates… | Sparkle updates |

The app also responds to URLs, handy for Shortcuts or scripts: `magictouch://toggle`,
`magictouch://pause?minutes=30`, `magictouch://resume` and `magictouch://reload`.
