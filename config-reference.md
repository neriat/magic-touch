---
title: Configuration reference
---

# Configuration reference

_Generated from [`schema/v1.json`](schema/v1.json) (`Schema/magictouch-config.schema.json`). Do not edit by hand._

The config file is ~/Library/Application Support/MagicTouch/config.json, written by hand (docs/06). IDs are optional; zones and profiles are referenced by name.

Point `"$schema"` at `https://neriat.github.io/magic-touch/schema/v1.json` so editors autocomplete and check the file. Run `mtctl validate` to check a file, including conflicts with built-in trackpad gestures. For a commented example of every gesture and action, see [`config.example.jsonc`](https://github.com/neriat/magic-touch/blob/main/config.example.jsonc).

## Top level

| Key | Type | Required | Notes |
|---|---|---|---|
| `$schema` | string |  |  |
| `schemaVersion` | `1` | yes |  |
| `settings` | [settings](#def-settings) |  |  |
| `zones` | array of [zone](#def-zone) |  |  |
| `profiles` | array of [profile](#def-profile) |  |  |
| `rules` | array of [rule](#def-rule) |  |  |

No other keys are allowed.

## Definitions

Jump to: [rule](#def-rule) · [trigger](#def-trigger) · [gesture](#def-gesture) · [action](#def-action) · [systemCommand](#def-systemCommand) · [zone](#def-zone) · [profile](#def-profile) · [settings](#def-settings) · [thresholds](#def-thresholds) · [adjustTarget](#def-adjustTarget) · [direction](#def-direction) · [edge](#def-edge) · [modifier](#def-modifier) · [modifiers](#def-modifiers) · [mouseButton](#def-mouseButton) · [rect](#def-rect) · [systemKey](#def-systemKey) · [uuid](#def-uuid) · [windowCommand](#def-windowCommand) · [zonePreset](#def-zonePreset)

<a id="def-rule"></a>

### rule

| Key | Type | Required | Notes |
|---|---|---|---|
| `id` | [uuid](#def-uuid) |  |  |
| `name` | string | yes | min length 1 |
| `enabled` | boolean |  |  |
| `dryRun` | boolean |  |  |
| `profile` | string |  | A profile name; defaults to "Default". |
| `profileID` | [uuid](#def-uuid) |  |  |
| `priority` | integer |  | ≥ -10, ≤ 10 |
| `cooldownMs` | integer |  | ≥ 0 |
| `trigger` | [trigger](#def-trigger) | yes |  |
| `action` | [action](#def-action) | yes |  |
| `feedback` | object (below) |  |  |
| `icon` | string |  |  |
| `notes` | string |  |  |

No other keys are allowed.

#### `feedback`

| Key | Type | Required | Notes |
|---|---|---|---|
| `hud` | boolean |  |  |
| `haptic` | boolean |  |  |
| `sound` | boolean |  |  |

No other keys are allowed.

<a id="def-trigger"></a>

### trigger

| Key | Type | Required | Notes |
|---|---|---|---|
| `fingers` | integer | yes | ≥ 1, ≤ 5 |
| `zone` | string or null |  | A zone name, a preset key or name, or "Whole Pad". |
| `zoneID` | [uuid](#def-uuid) or null |  |  |
| `zoneMode` | `"start"` \| `"stay"` \| `"centroid"` |  |  |
| `gesture` | [gesture](#def-gesture) | yes |  |
| `thresholds` | [thresholds](#def-thresholds) |  |  |
| `claimEarly` | boolean |  |  |

No other keys are allowed.

<a id="def-gesture"></a>

### gesture

A gesture object, or just its type for gestures without parameters ("tap").

One of these plain values: `"tap"`, `"doubleTap"`, `"longPress"`.

Objects are told apart by `type`: `tap`, `doubleTap`, `longPress`, `swipe`, `edgeSwipe`, `slide`, `pinch`, `rotate`, `tipTap`.

#### `tap`

`{"type": "tap"}` — no other keys.

#### `doubleTap`

`{"type": "doubleTap"}` — no other keys.

#### `longPress`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"longPress"` | yes |  |
| `repeatIntervalMs` | integer |  | ≥ 50 |

No other keys are allowed.

#### `swipe`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"swipe"` | yes |  |
| `direction` | [direction](#def-direction) | yes |  |

No other keys are allowed.

#### `edgeSwipe`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"edgeSwipe"` | yes |  |
| `edge` | [edge](#def-edge) | yes |  |
| `direction` | [direction](#def-direction) | yes |  |

No other keys are allowed.

#### `slide`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"slide"` | yes |  |
| `axis` | `"vertical"` \| `"horizontal"` | yes |  |
| `invert` | boolean |  |  |

No other keys are allowed.

#### `pinch`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"pinch"` | yes |  |
| `direction` | `"in"` \| `"out"` | yes |  |
| `continuous` | boolean |  |  |

No other keys are allowed.

#### `rotate`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"rotate"` | yes |  |
| `direction` | `"cw"` \| `"ccw"` | yes |  |
| `continuous` | boolean |  |  |

No other keys are allowed.

#### `tipTap`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"tipTap"` | yes |  |
| `side` | `"left"` \| `"right"` | yes |  |

No other keys are allowed.


<a id="def-action"></a>

### action

What happens (docs/05). "none" may be written as a plain string.

One of these plain values: `"none"`.

Objects are told apart by `type`: `none`, `mouseClick`, `keyShortcut`, `systemKey`, `adjust`, `stepped`, `system`, `openApp`, `openURL`, `openFile`, `shortcut`, `appleScript`, `shell`, `window`, `sequence`.

#### `none`

`{"type": "none"}` — no other keys.

#### `mouseClick`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"mouseClick"` | yes |  |
| `button` | [mouseButton](#def-mouseButton) | yes |  |
| `count` | integer |  | ≥ 1, ≤ 3 |
| `modifiers` | [modifiers](#def-modifiers) |  |  |

No other keys are allowed.

#### `keyShortcut`

Use "keys": "cmd+shift+t", or keyCode with modifiers.

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"keyShortcut"` | yes |  |
| `keys` | string |  |  |
| `keyCode` | integer |  | ≥ 0, ≤ 127 |
| `modifiers` | [modifiers](#def-modifiers) |  |  |
| `display` | string |  |  |

No other keys are allowed.

#### `systemKey`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"systemKey"` | yes |  |
| `key` | [systemKey](#def-systemKey) | yes |  |
| `fine` | boolean |  |  |

No other keys are allowed.

#### `adjust`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"adjust"` | yes |  |
| `target` | [adjustTarget](#def-adjustTarget) | yes |  |
| `fine` | boolean |  |  |
| `invert` | boolean |  |  |

No other keys are allowed.

#### `stepped`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"stepped"` | yes |  |
| `increase` | [action](#def-action) | yes |  |
| `decrease` | [action](#def-action) | yes |  |

No other keys are allowed.

#### `system`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"system"` | yes |  |
| `command` | [systemCommand](#def-systemCommand) | yes |  |

No other keys are allowed.

#### `openApp`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"openApp"` | yes |  |
| `bundleID` | string | yes | min length 1 |
| `toggle` | boolean |  |  |

No other keys are allowed.

#### `openURL`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"openURL"` | yes |  |
| `url` | string | yes | min length 1 |

No other keys are allowed.

#### `openFile`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"openFile"` | yes |  |
| `path` | string | yes | min length 1 |
| `withAppBundleID` | string |  |  |

No other keys are allowed.

#### `shortcut`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"shortcut"` | yes |  |
| `name` | string | yes | min length 1 |

No other keys are allowed.

#### `appleScript`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"appleScript"` | yes |  |
| `source` | string | yes | min length 1 |

No other keys are allowed.

#### `shell`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"shell"` | yes |  |
| `command` | string | yes | min length 1 |
| `shell` | string |  |  |
| `timeoutSec` | integer |  | ≥ 1 |

No other keys are allowed.

#### `window`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"window"` | yes |  |
| `command` | [windowCommand](#def-windowCommand) | yes |  |

No other keys are allowed.

#### `sequence`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"sequence"` | yes |  |
| `steps` | array of [action](#def-action) | yes |  |
| `delayMs` | integer |  | ≥ 0 |

No other keys are allowed.


<a id="def-systemCommand"></a>

### systemCommand

One of these plain values: `"missionControl"`, `"appExpose"`, `"showDesktop"`, `"launchpad"`, `"notificationCenter"`, `"spotlight"`, `"nextSpace"`, `"previousSpace"`, `"lockScreen"`, `"sleepDisplay"`, `"dictation"`, `"siri"`, `"forceQuitDialog"`.

Objects are told apart by `type`: `switchToSpace`, `screenshot`.

#### `switchToSpace`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"switchToSpace"` | yes |  |
| `space` | integer | yes | ≥ 1, ≤ 9 |

No other keys are allowed.

#### `screenshot`

| Key | Type | Required | Notes |
|---|---|---|---|
| `type` | `"screenshot"` | yes |  |
| `kind` | `"interactive"` \| `"selection"` \| `"fullScreen"` | yes |  |

No other keys are allowed.


<a id="def-zone"></a>

### zone

A zone, or the key of a preset such as "rightEdge". A zone named like a preset may omit its rect.

One of these plain values: [zonePreset](#def-zonePreset).

#### Object form

| Key | Type | Required | Notes |
|---|---|---|---|
| `id` | [uuid](#def-uuid) |  |  |
| `name` | string |  | min length 1 |
| `rect` | [rect](#def-rect) |  |  |
| `color` | string |  | pattern `^#[0-9A-Fa-f]{6}$` |
| `builtInPreset` | [zonePreset](#def-zonePreset) |  |  |

No other keys are allowed.


<a id="def-profile"></a>

### profile

| Key | Type | Required | Notes |
|---|---|---|---|
| `id` | [uuid](#def-uuid) |  |  |
| `name` | string | yes | min length 1 |
| `enabled` | boolean |  |  |
| `scope` | object (below) or object (below) or object (below) |  |  |

No other keys are allowed.

<a id="def-settings"></a>

### settings

App-wide settings. Every key is optional and defaults (docs/06 §2).

| Key | Type | Required | Notes |
|---|---|---|---|
| `thresholds` | [thresholds](#def-thresholds) |  |  |
| `launchAtLogin` | boolean |  |  |
| `showMenuBarIcon` | boolean |  |  |
| `showDockIcon` | boolean |  |  |
| `hud` | object (below) |  |  |
| `haptics` | boolean |  |  |
| `sound` | boolean |  |  |
| `palmRejection` | boolean |  |  |
| `ignoreAfterTypingMs` | integer |  | ≥ 0 |
| `disabledDeviceIDs` | array of integer |  |  |
| `globalDryRun` | boolean |  |  |
| `pauseShortcutName` | string |  |  |
| `logLevel` | `"debug"` \| `"info"` \| `"notice"` \| `"error"` |  |  |

No other keys are allowed.

#### `hud`

| Key | Type | Required | Notes |
|---|---|---|---|
| `enabled` | boolean |  |  |
| `position` | `"bottom"` \| `"top"` \| `"nearCursor"` |  |  |
| `size` | `"small"` \| `"regular"` \| `"large"` |  |  |
| `showDryRun` | boolean |  |  |
| `showErrors` | boolean |  |  |

No other keys are allowed.

<a id="def-thresholds"></a>

### thresholds

Recognition thresholds (docs/04 §5.1). Distances are fractions of the pad's shorter side; times are seconds.

| Key | Type | Required | Notes |
|---|---|---|---|
| `settleTime` | number |  | ≥ 0 |
| `tapMaxDuration` | number |  | ≥ 0 |
| `tapMaxMovement` | number |  | ≥ 0 |
| `doubleTapInterval` | number |  | ≥ 0 |
| `longPressDuration` | number |  | ≥ 0 |
| `swipeMinDistance` | number |  | ≥ 0 |
| `swipeMaxDuration` | number |  | ≥ 0 |
| `swipeDirectionRatio` | number |  | ≥ 1 |
| `swipeFireMode` | `"onThreshold"` \| `"onLift"` |  |  |
| `slideActivation` | number |  | ≥ 0 |
| `slideStep` | number |  | > 0 |
| `slideAcceleration` | boolean |  |  |
| `pinchMinScale` | number |  | ≥ 0 |
| `rotateMinAngleDeg` | number |  | ≥ 0 |
| `edgeWidth` | number |  | ≥ 0 |
| `palmSizeThreshold` | number |  | ≥ 0 |
| `palmAxisThreshold` | number |  | ≥ 0 |
| `edgeIgnoreMargin` | number |  | ≥ 0 |

No other keys are allowed.

<a id="def-adjustTarget"></a>

### adjustTarget

Type: `"volume"` \| `"brightness"` \| `"keyboardBacklight"` \| `"scrollVertical"` \| `"scrollHorizontal"` \| `"zoom"` \| `"tabs"` \| `"spaces"`.


<a id="def-direction"></a>

### direction

Type: `"up"` \| `"down"` \| `"left"` \| `"right"` \| `"upLeft"` \| `"upRight"` \| `"downLeft"` \| `"downRight"`.


<a id="def-edge"></a>

### edge

Type: `"left"` \| `"right"` \| `"top"` \| `"bottom"`.


<a id="def-modifier"></a>

### modifier

Type: `"cmd"` \| `"opt"` \| `"ctrl"` \| `"shift"` \| `"fn"`.


<a id="def-modifiers"></a>

### modifiers

Type: array of [modifier](#def-modifier).


<a id="def-mouseButton"></a>

### mouseButton

Type: `"left"` \| `"right"` \| `"middle"` \| `"back"` \| `"forward"`.


<a id="def-rect"></a>

### rect

Normalized rectangle, origin bottom-left, at least 0.05 × 0.05.

| Key | Type | Required | Notes |
|---|---|---|---|
| `x` | number | yes | ≥ 0, ≤ 1 |
| `y` | number | yes | ≥ 0, ≤ 1 |
| `width` | number | yes | ≥ 0.05, ≤ 1 |
| `height` | number | yes | ≥ 0.05, ≤ 1 |

No other keys are allowed.

<a id="def-systemKey"></a>

### systemKey

Type: `"volumeUp"` \| `"volumeDown"` \| `"mute"` \| `"brightnessUp"` \| `"brightnessDown"` \| `"keyboardBacklightUp"` \| `"keyboardBacklightDown"` \| `"playPause"` \| `"next"` \| `"previous"` \| `"fastForward"` \| `"rewind"`.


<a id="def-uuid"></a>

### uuid

Type: string (pattern `^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$`).


<a id="def-windowCommand"></a>

### windowCommand

Type: `"leftHalf"` \| `"rightHalf"` \| `"topHalf"` \| `"bottomHalf"` \| `"maximize"` \| `"center"` \| `"restore"` \| `"minimize"` \| `"close"` \| `"fullscreenToggle"` \| `"nextDisplay"`.


<a id="def-zonePreset"></a>

### zonePreset

Type: `"leftEdge"` \| `"rightEdge"` \| `"topEdge"` \| `"bottomEdge"` \| `"topLeft"` \| `"topRight"` \| `"bottomLeft"` \| `"bottomRight"` \| `"leftHalf"` \| `"rightHalf"` \| `"center"`.
