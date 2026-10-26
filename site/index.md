---
title: Magic Touch
---

# Magic Touch

Magic Touch is a small menu-bar app for macOS 26 (Tahoe) and later on Apple silicon. It adds
**custom trackpad gestures**: taps, double-taps, long-presses, swipes, edge swipes, slides,
pinches, rotations, tip-taps, and physical clicks, double clicks and long clicks, with 1 to 5 fingers, limited to **zones** of the trackpad and
to **per-app profiles**. Each gesture runs an action: a mouse click, a keyboard shortcut, a
media key, volume or brightness, Mission Control and Spaces, opening an app, URL or file, a
Shortcut, an AppleScript, a shell command, or window moves.

Version 1.0 is driven by a plain `config.json` file that reloads as you save it, and comes
with the `mtctl` command-line tool to check, simulate and debug gestures.

## Install

**Homebrew** (recommended, updates through Homebrew or the app):

```sh
brew install --cask neriat/tap/magic-touch
```

**DMG:** download `MagicTouch-X.Y.Z.dmg` from the
[latest release](https://github.com/neriat/magic-touch/releases/latest), open it and drag
**Magic Touch** to **Applications**.

Requirements: macOS 26 or later, an Apple silicon Mac, and a built-in trackpad or a Magic
Trackpad.

The app updates itself with Sparkle (menu ▸ **Check for Updates…**).

## Documentation

- [Getting started](getting-started.html): first launch, permissions and your first rule.
- [Configuration reference](config-reference.html): every key of `config.json`, generated
  from the JSON Schema.
- [`mtctl` reference](mtctl.html): the command-line tool.
- [FAQ](faq.html): permissions, conflicts with built-in gestures, updates and uninstalling.

The JSON Schema is published at
[`schema/v1.json`](schema/v1.json); point `"$schema"` at
`https://neriat.github.io/magic-touch/schema/v1.json` and editors such as VS Code autocomplete
and check your config as you type.

## Source

Magic Touch is MIT-licensed. Source, issues and releases:
[github.com/neriat/magic-touch](https://github.com/neriat/magic-touch).
