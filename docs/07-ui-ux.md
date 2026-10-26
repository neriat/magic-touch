# 07 — UI / UX

> **Scope note.** **§0** is the v1.0 interface. Everything from §1 onward describes the **Phase 2 GUI** ([12](12-roadmap.md#phase-2--gui-optional-after-10)). **G1 is implemented:** the app shape (§1), the main window with the rules list and the rule editor (§3, §3.1, §3.2) and the G1 subset of the menus (§9). Each of those sections ends with an **As built (G1)** note that says what differs from the text above it. **G2 is implemented too:** the trackpad canvas (§2), its use in the rule editor (§3.2 item 2) and the Zones screen (§4), with **As built (G2)** notes. **G5 completes Phase 2:** the Profiles screen (§5), Settings (§6), Permissions and onboarding (§7), the full menus (§9) and the Gesture Cheat Sheet, each with an **As built (G5)** note. The Playground, Live View and Gesture Trainer were dropped from the product and are not coming back; the New Rule sheet (§3.3) was not built.

## 0. v1.0 user interface: menu bar and HUD

In v1.0 the app is a menu-bar agent (`LSUIElement = YES`). It has no main window. The config file is the interface for defining rules, and the menu bar gives control and visibility.

### 0.1 Menu bar icon
- Magic Touch's own hand: a pointing hand drawn for this app (not an SF Symbol: Apple's licence doesn't allow SF Symbols as an app's mark). It ships as three template images in `Assets.xcassets`, each 18 pt on a 24-unit grid with a 1.8 stroke:
  - `MenuBarIdle`: the hand as an outline, when enabled.
  - `MenuBarFired`: for 0.5 s after a rule fires, the hand fills and two short arcs flash at the fingertip. The border opens on both sides of the pointing finger (a 1.8 gap next to the fist and where the thumb tucks in), so the filled shape still reads as a hand at 16 px instead of a blot. This is a lightweight "it fired" signal even with the HUD off. It respects Reduce Motion.
  - `MenuBarPaused`: the idle hand at 45% opacity, when paused or disabled. It stays the same hand rather than switching to a different symbol; a slash through this hand cut the pointing finger and stopped it reading.
- A small ⚠︎ badge when `activity.issues` is not empty.
- The same hand is used everywhere else in the UI, never an SF Symbols hand: the custom symbols `mt.hand` (outline: the Rules sidebar, empty states, onboarding), `mt.hand.fired` (the HUD, the Gestures settings pane, "Waiting for a gesture…"), `mt.hand.hold` and `mt.hand.tiptap` (gesture glyphs, §2) and `mt.hand.trackpad` (a pad with the hand reaching into it: trackpads in Devices, "No rules yet"). Custom symbols scale with the text next to them like SF Symbols. `Image(symbol:)` and `Label(_:symbol:)` in `App/AppSymbols.swift` take either kind of name.
- The images are generated, never edited by hand: `brand/scripts/build_icons.py` flattens the hand's stroke geometry into plain filled paths (asset catalogs render only a subset of SVG) and writes the three image sets, the custom symbols and the app icon layer.

### 0.2 Menu (`MenuBarExtra`, `.menu` style)

```
✓ Enabled                               ⌘E
  Paused until 14:30                        (only while paused)
  Pause                                ▸  For 15 Minutes / For 1 Hour / Until Tomorrow / Resume
  Dry Run (log gestures, don't run actions)
──────────────
  Recent                               ▸  Middle Click — 3-finger tap — 2s ago
                                          Volume Strip — 2-finger slide — 1m ago
                                          (Show Log…)
  ⚠ Issues (2)                         ▸  Accessibility not granted…        → opens System Settings
                                          Config: 1 invalid rule…           → opens config in editor
──────────────
  Open Config                          ⌘O   (opens config.json in the default JSON editor)
  Reveal Config in Finder
  Reload Config                        ⌘R
  Show Log                             ⌘L   (opens magictouch.log in Console.app)
──────────────
  Launch at Login                           (checkmark; SMAppService)
  Approve Launch at Login in System Settings…  (only while macOS waits for approval)
  Check for Updates…                        (Sparkle; local builds without a key explain that updates are off)
  About Magic Touch
  Quit Magic Touch                     ⌘Q
```

- "Issues" is shown only when there are issues. Each item runs its fix action.
- "Recent" lists the last 5 triggers. Dry-run triggers are marked "(dry run)".
- "Pause ▸ Until Tomorrow" pauses until midnight. "Resume" is shown only while paused.
- Dry Run here is the menu's own switch (persisted); the config's `settings.globalDryRun` also applies.
- The app handles the URL scheme of [09 §9](09-system-integration.md#9-single-instance-and-url-scheme): `toggle`, `pause?minutes=N`, `resume`, `reload` and `request-accessibility` (shows the system prompt; used by `mtctl doctor --fix`); Debug builds also handle `magictouch://debug/simulate` for the e2e cases ([13 §9](13-cli-and-verification.md#9-implementation-notes-m4)).
- Launch at Login is checked while the login item is enabled or waiting for approval ([09 §12](09-system-integration.md#12-implementation-notes-m5)).
- There is no window in v1.0. Since G1, **Edit Rules… (⌘,)** sits above Open Config and opens the rule editor window (§3).

### 0.3 HUD
- The optional on-screen toast described in §8. It is enabled by default with `settings.hud.enabled`.
- It confirms that a gesture fired, which is especially useful while the user is learning their rules.
- The continuous variant (a step arrow; a level bar for volume) arrived with `adjust` in M4 ([05 §7](05-actions.md#7-implementation-notes-m4)).
- It is skipped for actions that already make macOS show its own HUD (volume, brightness, keyboard backlight), so the Volume Strip shows only the native volume HUD. A rule's `feedback.hud` override wins ([05 §3](05-actions.md#3-feedback)).

### 0.4 Notifications
On first launch, the app posts one user notification: "Magic Touch is running. Edit your gestures in config.json." Clicking it opens the config. Later problems do not use notifications; they go to Issues in the menu.

**As built (G5).** The onboarding window (§7) replaces this notification and the first-launch Accessibility prompt: when the wizard opens at launch, neither is shown (the wizard's Accessibility page asks instead).

---

## 1. App shape (Phase 2)

- **Menu-bar-first.** The app runs with `LSUIElement = YES` (activation policy `.accessory`).
  - Opening the main window switches the policy to `.regular`, so the app gets a Dock icon and a main menu while the window is open. Closing the last window switches back.
  - If Settings ▸ "Show Dock icon" is on, the policy stays `.regular` permanently.
- SwiftUI `App` scenes:

```swift
@main struct MagicTouchApp: App {
    @State var coordinator = AppCoordinator()
    var body: some Scene {
        MenuBarExtra { MenuBarMenu() } label: { MenuBarIcon() }      // .menuBarExtraStyle(.menu)
        Window("Magic Touch", id: "main") { MainView() }             // single main window
            .defaultSize(width: 1100, height: 720)
            .windowToolbarStyle(.unified)
            .commands { MagicTouchCommands() }
        Window("Welcome to Magic Touch", id: "onboarding") { OnboardingView() }
            .windowResizability(.contentSize)
    }
}
```

- The HUD is an AppKit `NSPanel` managed by `HUDController`, not a SwiftUI scene. See §8.

**As built (G1).** The scenes are the `MenuBarExtra` and one `Window("Magic Touch", id: "main")` with `.defaultLaunchBehavior(.suppressed)` and `.restorationBehavior(.disabled)`, so it never opens at launch; the menu's **Edit Rules… (⌘,)** opens it. The window switches the activation policy to `.regular` when it appears and back to `.accessory` when it closes, unless `settings.showDockIcon` is on. There is no onboarding window yet (G3).

**As built (G5).** Two more `Window` scenes: `"onboarding"` (Welcome to Magic Touch, `.windowResizability(.contentSize)`, presented at launch only on first launch) and `"cheatsheet"` (Gesture Cheat Sheet). Every window switches the activation policy through one `WindowPolicy` that counts open windows, so closing one window while another is open keeps the Dock icon, and `settings.showDockIcon` keeps it permanently. `MenuBarExtra(isInserted:)` follows `settings.showMenuBarIcon`; with the icon hidden the main window opens at launch, and opening the app again (Finder, Spotlight) shows it.

## 2. Visual language

- **Liquid Glass (macOS 26):**
  - The sidebar and toolbars use the system glass automatically.
  - Floating controls over the trackpad canvas use `.glassEffect(.regular, in: .capsule)` inside a `GlassEffectContainer`. These controls are the finger-count picker, the zone toolbar and the dry-run pill.
  - The HUD uses `.glassEffect(.regular.tint(accent))`.
- **The trackpad canvas** is the hero visual, shown in the editor and Zones.
  - A rounded rectangle (corner radius 4% of width) with the device aspect ratio.
  - A subtle inner shadow, and a faint 10% grid that can be toggled.
  - Fill: `Color(nsColor: .controlBackgroundColor)` with a glass overlay.
  - Zones are drawn as translucent fills at 18% opacity in the zone's color, with a 1.5 pt stroke and the label in the top-left corner.
  - The active zone pulses at 35% opacity while fingers are inside it.
- **Fingers:** each touch is drawn as a circle with diameter proportional to `size` (clamped to 18–44 pt).
  - When `majorAxis` and `minorAxis` are available, it is drawn as an ellipse rotated by `angle`.
  - Colors come from a 10-color palette, chosen by `id % 10`.
  - A small ID label sits inside each finger.
  - Trails are 300 ms polylines that fade out.
  - A velocity arrow is shown when the speed is above 0.2/s.
- **Gesture glyphs:** use SF Symbols in the UI, except for hands: the app never uses SF Symbols' hands and draws its own (§0.1), as custom symbols named `mt.hand…`. Mapped like this:
  - tap: `mt.hand.fired` (the hand filled, with the two tap arcs)
  - double-tap: `mt.hand.fired` with a "2×" badge
  - long-press: `mt.hand.hold` (the filled hand under one unbroken arc)
  - swipe: `arrow.up` and the other arrows
  - edge-swipe: `rectangle.righthalf.inset.filled.arrow.right`
  - slide: `slider.vertical.3`
  - pinch: `arrow.down.right.and.arrow.up.left`
  - rotate: `arrow.trianglehead.2.clockwise.rotate.90`
  - tip-tap: `mt.hand.tiptap` (the outline hand with a dot where the second finger taps)
  - click, double-click, long click (M7): `cursorarrow.click`, `cursorarrow.click.2` and `cursorarrow.click.badge.clock`. A pointer, not a hand, so it stays apart from the tap glyphs.
- **Action icons:** every action type has an SF Symbol. Apps use their app icon from `NSWorkspace.icon(forFile:)`.
- **Typography:** system fonts only. Use `.title2` for section headers and `.callout` for descriptions. Use monospaced digits for numeric values.
- **Color:** use the system accent color, and use zone colors only on the canvas. Support both light and dark mode, and Increase Contrast (thicker strokes, no translucency).
- **Motion:** the gesture preview animations use `PhaseAnimator`/`KeyframeAnimator`. They respect `accessibilityReduceMotion` by showing static arrows instead.

**As built (G2).** The canvas is one reusable SwiftUI view (`TrackpadCanvas`), static — it never shows touches (there are no fingers, trails or velocity arrows: the live views were dropped). The pad uses the built-in trackpad's `surfaceSizeMM` (else the first device's, else 16:10), a corner radius of 4% of its width, an inner shadow and the faint 10% grid (a toggle on the Zones screen, off in the rule editor's small preview). Zones are drawn at 18% opacity (35% when selected) with a 1.5 pt stroke (2.5 pt selected; +1 pt and more opacity with Increase Contrast) and their name in the top-left corner, or the bottom-left when a zone drawn above covers that corner (Left Edge under Top Edge). Smaller zones are drawn above larger ones and the selected zone on top. The conversion between pad coordinates (origin bottom-left) and view coordinates is `CanvasMapping` in `RuleEditing`, the one helper [03 §4](03-touch-input.md#4-coordinate-system) asks for; hit-testing and the drag math live next to it and are unit-tested. Each zone is an accessibility element with its name and its frame as text ("x 80%, y 0%, 20% × 100%"). The floating glass controls over the canvas are plain controls under it, and the active-zone pulse is not built (no live fingers).

### App icon

The app icon is the menu-bar hand (§0.1): the outline hand with the two tap arcs, one flat colour on a plain squircle. The fired state's solid hand is not used at icon sizes, where it reads as a blot. The outline is drawn heavier than in the menu bar (2.2 instead of 1.8) so it holds at 32 px in the Dock.

It is an Icon Composer file, `App/Resources/AppIcon.icon`, with one layer (`Assets/hand.svg`, generated by `brand/scripts/build_icons.py`), no glass, no shadow, no gradient:
- **Light:** near-black hand (#16181D) on warm off-white (#F2F1EE).
- **Dark:** off-white hand (#F2F1EE) on dark grey (#1D2026).
- **Tinted:** automatic.

`ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` (project.yml) makes actool emit `AppIcon.icns` and set `CFBundleIconName`.

## 3. Main window

The main window is a `NavigationSplitView` with a sidebar, a content column and an inspector for Rules. The other sections use two columns.

```
┌───────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●   Magic Touch          [● Enabled ▾]   [Dry Run ◯]          [+ New Rule] │
├──────────────┬────────────────────────────────┬───────────────────────────────┤
│ LIBRARY      │ 🔍 Search rules                 │  Rule: Volume Strip            │
│ ▸ Rules   12 │ ───────────────────────────────│ ┌───────────────────────────┐ │
│ ▸ Zones    6 │ DEFAULT                         │ │      (trackpad canvas)     │ │
│ ▸ Profiles 3 │ ◉ Middle Click     3·tap  🖱   │ │                     ┌───┐ │ │
│              │ ◉ Volume Strip   2·↕ R.Edge 🔊 │ │                     │ ↕ │ │ │
│              │ ○ Launch Terminal 2·↑ L.Edge ⌨ │ │                     │●● │ │ │
│              │ ⚠ Mission Control 4·↑   ▣     │ │                     └───┘ │ │
│              │ SAFARI                          │ └───────────────────────────┘ │
│              │ ◉ Close Tab      3·↓ T.Edge ⌘W │  Fingers  [1][2̲][3][4][5]       │
│ APP          │                                 │  Zone     [Right Edge     ▾]    │
│ ▸ Settings   │                                 │  Mode     (●) Start in ( ) Stay │
│ ▸ Permissions│                                 │  Gesture  [Slide ↕         ▾]   │
│ ▸ About      │                                 │  Action   [🔊 Adjust Volume ▾]  │
│              │                                 │  ▸ Advanced thresholds          │
│ ⚠ 1 issue    │                                 │  [▶ Test this rule]  [Delete]   │
└──────────────┴────────────────────────────────┴───────────────────────────────┘
```

Toolbar:
- The **global enable** toggle, which has a menu: Pause 15 min / 1 h / Until tomorrow / Resume.
- The **Dry Run** toggle.
- **New Rule** (⌘N).
- The search field.

### 3.1 Rules list
- Rules are grouped by profile, with collapsible section headers that show the profile scope icon (globe or app icons).
- Each row shows:
  - an enable toggle (a small switch)
  - the name
  - a **trigger chip**: a compact glyph such as `2·↕` with the zone name
  - an action icon and a short label
  - a badge: ⚠ conflict, ⛔ invalid, 🧪 dry-run, or ⚡ fired recently (a flash for 1 s when the rule fires)
- **Interactions:**
  - drag to reorder (this sets `priority` within ties) or to move a rule to another profile
  - context menu: Duplicate, Test, Enable/Disable, Move to Profile ▸, Export…, Delete
  - multi-select with bulk enable, disable, delete or export
- **Empty state:** an illustration of the trackpad with the text "No rules yet", and buttons for **Add Starter Pack** and **New Rule**.

### 3.2 Rule inspector / editor
The editor runs top to bottom as a single form (`Form` with `.formStyle(.grouped)`):

1. **Name.** Auto-generated ("2-finger slide on Right Edge → Volume") until the user edits it.
2. **Trackpad canvas.** It shows the selected zone highlighted, the other zones dimmed, and an animated preview of the gesture: ghost fingers that perform it, looping every 1.6 s.
   - Clicking the canvas focuses the zone picker.
   - Option-drag on the canvas creates a new custom zone right there.
3. **Fingers:** a segmented control with 1–5 finger glyphs.
4. **Zone:**
   - A menu with Whole Pad, the presets, custom zones, "New Zone…" and "Edit Zones…".
   - A **Zone mode** radio: Start in / Stay in / Centroid. Each option has a help popover with a mini illustration.
5. **Gesture:** a menu grouped by family (Taps, Swipes, Continuous, Two-handed). The chosen gesture reveals its parameters:
   - direction: a 4- or 8-way picker drawn as an arrow compass
   - axis and invert for slide
   - edge for edge-swipe
   - side for tip-tap
   - repeat interval for long-press and long click
6. **Action:** a menu grouped by category (Mouse, Keyboard, Media & System, Open, Scripts, Window, Other). The chosen type reveals its fields:
   - keyboard: a shortcut recorder
   - open app: an app picker (an NSOpenPanel limited to `.app`, plus a searchable list of running and installed apps)
   - shortcut: a picker filled from `shortcuts list`
   - AppleScript and shell: a code editor, using a monospaced `TextEditor` with line numbers, and a **Run now** button that shows the output
   - sequence: a reorderable list of sub-actions
   - adjust: target, plus Fine steps and Invert toggles
7. **Feedback** (disclosure): HUD, haptic, sound. Each is set to Inherit, On or Off.
8. **Advanced** (disclosure): the threshold sliders that apply to this gesture, each with a "Reset to global" button. Also priority, cooldown and claim early.
9. **Conflicts** (shown only when present): a list of warnings from `ConflictAnalyzer`, each with a fix button. The fixes are:
   - "Disable other rule"
   - "Open Trackpad Settings"
   - "Restrict to zone…"
10. **Footer:**
    - **Test this rule** puts the rule in dry run and shows the outcome of the next session under the canvas: recognized, or the failure reason.
    - Revert and Delete.

Edits apply live. They save with a 300 ms debounce and support undo through `UndoManager`. A **new rule starts with `dryRun = true`**. The editor shows a banner, "This rule is in test mode — it won't run its action", with a button labelled **Go Live**.

**As built (G1).**
- **Window.** A three-column `NavigationSplitView`. The sidebar has **Rules** (all rules) and one entry per profile, which filters the list and is a drop target for moving rules; Zones came with G2 (§4); Settings, Permissions and About are not there yet (G3). The toolbar has the Enabled and Dry Run switches, New Rule and the search field. The Enabled switch shows the menu-bar hand (§0.1): the outline when on, the dimmed hand when off. Refused edits and an unusable config file show in a glass banner at the bottom of the window.
- **Rules list (§3.1).** As described, with these differences: the "invalid" badge is the row's leading icon (an invalid rule has no switch), and the context menu has no Export… (import and export are not built). Invalid rules stay listed and can be deleted or reordered; selecting one shows its error and an Open config.json button. Reordering is within a profile (it changes the order in the file, which breaks priority ties); dragging a row onto another profile's section or sidebar entry moves it there. With several rules selected the inspector offers Enable, Disable, Duplicate and Delete.
- **Rule editor (§3.2).** Items 1 and 3–10 are built in G1; item 2 arrived with G2 (see **As built (G2)** below). Notes on the items:
  - The gesture menu has the families Taps, Swipes and Continuous (there are no two-handed gestures). The direction is an 8-way compass (the diagonals make a swipe 8-way). Long-press has "Repeat while held" and its interval.
  - **As built (M7)** ([04 §14](04-gesture-engine.md#14-physical-clicks-m7)): the gesture menu has a **Clicks** family (Click, Double Click, Long Click) after Taps. Long Click has "Repeat while held" and its interval, like long-press. The thresholds section shows Longest click, Movement while pressed, Gap between clicks (double click) and Hold for (long click); Settings ▸ Gestures lists the four click thresholds. The trigger chip reads `3·click`, and the cheat sheet phrase "3-finger click".
  - Every action type has its fields. The shortcut recorder is built in (an `NSEvent` monitor; Escape cancels) with a `keys` text field as the keyboard-only path; KeyboardShortcuts is not used for it. The app picker lists running apps and the apps in /Applications, /System/Applications and ~/Applications, plus an Open panel. The Shortcuts picker runs `shortcuts list`. AppleScript and shell use a monospaced editor with **Run Now** and its output (no line numbers yet). Sequences have a step list with move up/down, remove and add; stepped actions nest two editors.
  - The loader's warnings for the rule (unknown keys, an app that is not installed, …) are listed under **Notes**.
  - **Conflicts** come from `ConflictAnalyzer` against the built-in gestures that are on, shown from both rules of a pair; the fixes are "Disable \"other rule\"" and "Open Trackpad Settings". "Restrict to zone…" is not built.
  - **Test This Rule (⌘T)** does not wait for a real gesture: it plays the rule's own gesture (from its fingers, zone and parameters) through the real engine in process, in dry run, with every other rule of the file, the way `mtctl simulate` does, and shows "Would fire", "\"X\" would fire instead" or the failure reason. A disabled rule is tested as if it were on. **Run Action Now** runs the action once.
  - **Saving.** Each control saves when it changes (text fields when submitted or when they lose focus; script editors also 1.5 s after typing stops), through the in-place editing of [06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1). An edit that would make the rule invalid is refused and not written; the form keeps the value with a **Revert** button and the banner says why. Undo and redo use the window's `UndoManager`.
  - The name is generated ("2-finger slide on Right Edge → Volume") and follows the trigger and action until the user types a name.
- **New Rule (§3.3).** The 3-step sheet is not built. ⌘N (or the toolbar button) adds a rule at once — 3-finger double-tap on the Whole Pad, action "Do Nothing", **in dry run**, in the sidebar's profile — and selects it in the editor, which shows the test-mode banner with **Go Live**.

**As built (G2).** The zone row has the zone menu (Whole Pad, the presets under their current names, custom zones) and **Edit Zones…**, which opens the Zones section at the rule's zone. Under it a small canvas shows the rule's zone highlighted and the other zones dimmed ("Whole Pad" when there is none); there is no animated gesture preview. **Option-drag** on it draws a new zone (snapped like on the Zones screen) and assigns it to the rule in one undoable edit. Clicking the canvas does not focus the zone menu. The G1 numeric popover is gone; the numbers are in the Zones inspector.

### 3.3 New Rule sheet (quick path)
⌘N opens a 3-step sheet with a large canvas:
1. **Choose the gesture.** The user picks the finger count, the zone and the gesture. The canvas previews it.
2. **Pick an action.** The action picker opens with a search field.
3. **Name & save.** The rule is saved in dry run, with Test and Go Live buttons.

## 4. Zones screen

```
┌ Zones ───────────────────────────────────────────────────────────────────┐
│ ┌──────────────────────────────────────────────┐  ZONES                   │
│ │ ┌────┐                               ┌──────┐│  ■ Right Edge   preset   │
│ │ │ L  │                               │  R   ││  ■ Left Edge    preset   │
│ │ │    │          (big canvas)          │      ││  ■ Top Edge     preset   │
│ │ │    │                               │      ││  ■ Volume Knob  custom   │
│ │ └────┘                               └──────┘│  [+ Add]  [Presets ▾]    │
│ └──────────────────────────────────────────────┘  ─────────────────────── │
│  [Grid ◉] [Snap to 5% ◉] [Show live fingers ◉]     Name  [Right Edge   ]  │
│                                                    Color [■ ▾]            │
│                                                    X 80%  Y 0%  W 20% H 100│
│                                                    Used by: 2 rules →     │
└───────────────────────────────────────────────────────────────────────────┘
```

- Drag on an empty area of the canvas to create a zone. Drag a zone to move it. There are 8 resize handles. Arrow keys nudge by 1%, and Shift+arrow nudges by 5%.
- Snap to a 5% grid and to other zones' edges. This can be turned off.
- With "Show live fingers" on, the user can place real fingers on the pad and see which zone they fall in. This is useful for sizing.
- A zone that rules use cannot be deleted without confirmation. The confirmation dialog lists the rules that use it and offers reassignment.
- "Reset preset" restores a preset zone's default rect.

**As built (G2).** **Zones** is a sidebar item (⌘2; Rules is ⌘1). The content column is the zone list and the detail column the big canvas with the inspector under it:
- **List.** Every zone of the file: declared zones plus the presets that rules name without declaring them. Each row has a color swatch, the name, a "preset" tag and the number of rules that use it. **+ Add** (also **File ▸ New Zone**, ⇧⌘N) adds "Zone N" at 35%/35%, 30% × 30% with the next free palette color; **Presets ▾** adds a preset that is not in the file yet with its default rectangle. The context menu and ⌫ delete.
- **Canvas.** Drag on the empty pad to draw a zone; drag a zone to move it; drag one of the selected zone's 8 handles (with resize cursors) to resize it. Each finished drag is one saved, undoable edit; the canvas shows the new rectangle while dragging. Arrow keys nudge the selected zone by 1% (⇧ 5%), ⌫ deletes it and Esc deselects. Zones stay inside the pad and at least 5% × 5%. **Snap** (one toggle) snaps edges to other zones' edges and the pad border when they are within 1.5%, else to the 5% grid. **Grid** shows the 10% grid. There is no "Show live fingers" (live finger views were dropped from the product).
- **Inspector.** Name (renaming updates the rules that use the zone), color (a row of palette swatches rather than a free color picker), X, Y, Width and Height in percent, **Used by N rules →** (shows those rules selected in the rules list), **Reset Preset** for presets (restores the default rectangle; the name and color stay) and **Delete Zone…**.
- **Delete.** A sheet lists the rules that use the zone and a **Move them to** menu (Whole Pad or another zone); a zone no rule uses is deleted after the same sheet. Rules are never left pointing at a missing zone.
- **Saving and checks** follow [06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1): a zone under 5% × 5% or outside the pad, a name that is empty, "Whole Pad", another zone's name or a preset's name is refused with a message, and nothing is written.

## 5. Profiles screen
- The list shows each profile with an enable switch and a scope summary (🌐 Global, or app icons).
- The editor holds:
  - the name
  - the scope picker: Global (with an Exclude list), Only in these apps, or Disable all gestures in these apps
  - an app list editor: add from running apps or /Applications through a searchable sheet, and remove
- The **"Active now"** indicator shows which profiles apply to the current frontmost app. It updates live.

**As built (G5).** **Profiles** is a Library item in the sidebar (⌘3); the per-profile sidebar entries that filter the rules list stay, under "Rules by Profile".
- **List** (content column): each profile with a small switch, its name, the scope summary ("Global", "Global, except Terminal", "Only in Safari and Mail", "No gestures in Zoom") with 🌐 or up to three app icons, its rule count, and an **Active** or **Blocking** tag. A bar on top reads "Active now in Safari: Safari, Default". **New Profile** (also File ▸ New Profile, ⌥⌘N) adds "Profile N", global. The context menu has Show Rules and Delete….
- **Editor** (detail column): Name (renaming rewrites the rules that name the profile), Enabled, "Active now", the scope picker (Global with an exception list, Only in these apps, Disable all gestures in these apps; switching keeps the app list), the app list with icons, names, bundle IDs and remove buttons, **Add App…** (the searchable picker of running apps and the apps in /Applications, /System/Applications and ~/Applications, plus Other…) and a bundle-ID field, "N rules in this profile →", and **Delete Profile…**.
- **Active now.** While the window is in front the frontmost app is Magic Touch itself, so the screen follows the last *other* app that was frontmost and resolves the profiles for it with the engine's own `CompiledRuleSet.profileActivity` ([04 §8](04-gesture-engine.md#8-context-frontmost-app-and-profiles)).
- **Delete** asks where the rules go: another profile (Default first) or deleted with it. **Default** can't be renamed or deleted (rules without a profile belong to it); changing it declares it in `"profiles"` the first time.
- Saving follows [06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1).

## 6. Settings screen (sections, `Form .grouped`)

| Section | Controls |
|---|---|
| **General** | Launch at login, Show menu bar icon, Show Dock icon, Global pause shortcut (recorder), Check for updates automatically, Check now |
| **Feedback** | HUD on/off, HUD position (bottom, top, near cursor), HUD size, Show dry-run triggers, Show errors; Haptic feedback; Sound |
| **Gestures** | Each threshold from 04 §5.1, as a slider with its value and a "?" help popover. Palm rejection; Ignore gestures for N ms after typing (needs Input Monitoring). Button: **Reset all to defaults** |
| **Devices** | A table of trackpads: name, built-in or Bluetooth, size, live fps, and an enable toggle. "Identify" shows live fingers from that device on the canvas |
| **System Gestures** | A read-only list of the built-in trackpad gestures and their on/off state (read from preferences), with conflicts marked. A button opens Trackpad Settings |
| **Advanced** | Log level, Open config folder, Edit config.json in default editor, Export Diagnostics…, Reset Magic Touch… (confirmation) |

**As built (G5).** **Settings** is an App item in the sidebar (⌘4; **Settings… ⌘,** in the app and status menus). The content column lists the panes (General, Feedback, Gestures, Devices, System Gestures, Permissions, Advanced) and the detail column shows the pane as a grouped `Form`. Every control saves when it changes, through the in-place editing of the `"settings"` object ([06 §1.2](06-data-model.md#12-editing-in-the-app-phase-2-g1)), with undo.
- **General.** Launch at Login (the `SMAppService` state of [09 §8](09-system-integration.md#8-login-item): while macOS waits for approval it says so, with **Open Login Items**; a copy on a disk image explains why it can't), Show menu bar icon, Show Dock icon, the global shortcut **Turn Magic Touch on or off** (`KeyboardShortcuts.Recorder`; the shortcut lives in `UserDefaults`, not in `config.json`, so `pauseShortcutName` is unused), Check for updates automatically (Sparkle's own setting) and Check Now. Both update controls are off, with an explanation, when the build has no Sparkle key.
- **Feedback.** HUD on/off, position, size, show dry-run triggers, show errors; haptics; sound. A note says that volume, brightness and keyboard backlight rules use the macOS HUD ([05 §3](05-actions.md#3-feedback)).
- **Gestures.** Every numeric threshold of [04 §5.1](04-gesture-engine.md), grouped as Timing, Movement and Palms (`SettingsCatalog` in `RuleEditing`): a slider, the value as a number you can type (ms, %, ×, °, mm), a **?** help popover and **Default** when it differs. Also Swipes fire (on threshold or on lift), slide acceleration, palm rejection, Ignore gestures after typing (Off, 150–1000 ms) with the Input Monitoring state and Open Settings, and **Reset All to Defaults…** (removes `thresholds`, `palmRejection` and `ignoreAfterTypingMs` from the file).
- **Devices.** The trackpads the runtime's `DeviceManager` already knows: name, built-in or Bluetooth/USB, size in mm, listening or not, and a switch that saves `settings.disabledDeviceIDs`. The pane only reads that list; it never enumerates, opens, starts or stops a device. The runtime applies the setting by unregistering (or registering) the device's frame callback ([03 §5.1](03-touch-input.md#51-never-stop-a-shared-device-101)). There is no live fps and no "Identify" (no live finger views).
- **System Gestures.** The built-in gestures from `SystemGestureReader` with on/off, finger count, whether Magic Touch can block them and where to change them; each rule that duplicates one is marked "Conflicts with …". **Open Trackpad Settings** and **Read Again**.
- **Permissions.** See §7.
- **Advanced.** Log level (it filters `magictouch.log`, [06 §2](06-data-model.md#2-swift-model-configmodel)), Show Log, the config path with Open Config Folder and Edit config.json, **Export Diagnostics…** (the `mtctl doctor --export` zip, built in the app from its own status without the touch check, scripts redacted) and **Reset Magic Touch…**: after a confirmation it backs up `config.json` and replaces it with the Starter Pack, turns Magic Touch on, ends a pause and the menu's dry run, and schedules the onboarding for the next launch. It leaves the login item, permissions and trackpad settings alone.

## 7. Permissions screen and onboarding

**The Permissions screen** shows a card for each permission:
- the status (✅ Granted, ⚠️ Missing, ➖ Not needed yet)
- what the permission enables
- the button **Open System Settings** (deep link)
- a **Re-check** button

Statuses refresh automatically when the app becomes active, and every 2 s while the screen is visible.

**Onboarding** is a separate window with these pages:
1. **Welcome.** Animated hero canvas (fingers drawing a swipe). "Magic Touch lets you add your own trackpad gestures."
2. **Touch check.** "Put two fingers on your trackpad." It shows the live mirror, and **verifies that MultitouchSupport works**. If it fails, show a help link.
3. **Accessibility.** Explains why it is needed (to click, type and stop scrolling inside your gesture zones). It shows the button **Open Settings** and polls `AXIsProcessTrusted()` until it returns true, then shows ✅ with the text "Continue".
4. **Input Monitoring** (optional; skip if not needed). It is only needed for "ignore after typing".
5. **Built-in gesture check.** Lists the conflicting system gestures with toggles that link out. Recommends turning off "Look up (tap with three fingers)" if Middle Click is wanted.
6. **Starter Pack.** A checklist of the Starter Pack rules, with the conflicting ones pre-unchecked.
7. **Try it.** "Tap with three fingers…", and the page confirms when the rule fires 🎉. Done.

**As built (G5).**
- **Permissions** is a pane of Settings, also in the sidebar (with a badge while Accessibility is missing) and in the status menu ("Accessibility Permission Missing…"). There are cards for Accessibility (Ask Again shows the system prompt; Open System Settings; Show App in Finder for dragging into the list — the `mtctl doctor --fix` steps), Input Monitoring ("Not needed yet" unless ignore-after-typing is on) and Automation (it can't be checked ahead of time; Open System Settings), plus **Re-check**. The pane re-reads `PermissionCenter` every 2 s while it is visible; the center also refreshes on activation.
- **Onboarding** is the `"onboarding"` window. Its pages and buttons come from `OnboardingFlow` (`RuleEditing`, unit-tested):
  1. **Welcome**, with a static trackpad canvas of the zones (no animated hero: there are no live finger views).
  2. **Accessibility**: Allow Access… (the system prompt) and Open System Settings. The page polls every second, and Continue unlocks when the grant arrives. **Skip for Now** moves on (the issue stays in the menu).
  3. **Input Monitoring**: optional, with Skip.
  4. **Built-in gestures**: the Starter Pack rules that duplicate a built-in gesture that is on, with the reason (from `ConflictAnalyzer`), Open Trackpad Settings and Check Again.
  5. **Starter Pack**: a checklist of the Starter Pack rules (chip and action). Rules that duplicate a built-in gesture that is on start unchecked; the others start as the pack (or the file) has them. **Save and Continue** turns the listed rules on or off in `config.json` and adds checked ones that are missing, in one undoable edit.
  6. **Done**: "Try it: tap the trackpad with three fingers", which turns into "Middle Click fired" when any rule fires; Open Magic Touch and Done.
  The **touch check** page was not built (no live mirror); `mtctl doctor` checks MultitouchSupport.
- The wizard opens at launch on the **first launch** only — when there was no `config.json` yet (the runtime then writes the Starter Pack) — until it is finished or closed (`MTOnboardingPending` and `MTOnboardingCompleted` in `UserDefaults`). **Help ▸ Show Onboarding** opens it again, and Reset Magic Touch schedules it again. UI tests open it with `--uitest-onboarding`.

## 8. HUD

- Borderless `NSPanel` with:
  - style `[.nonactivatingPanel, .hudWindow]`
  - level `.statusBar`
  - `collectionBehavior` set to `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`
  - `ignoresMouseEvents = true`
- The content is a SwiftUI `HUDView` hosted in an `NSHostingView`. It shows a capsule with glass, the action icon, the rule name, and a subtitle (the gesture glyph and text, such as "2·↕ Right Edge").
- **Continuous variant:** a horizontal level bar, shown only when a volume rule forces the Magic Touch HUD on (by default macOS's own volume HUD is enough; see [05 §3](05-actions.md#3-feedback)). Volume is read from CoreAudio through `AudioObjectGetPropertyData` with `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`. Brightness is not readable, so the bar shows a step arrow only.
- Animation: scale and fade in over 0.15 s, hold for 0.8 s, then fade out over 0.25 s. A new event replaces the current HUD instantly.
- The HUD appears on the screen that contains the cursor.

## 9. Menus

### 9.1 Menu bar extra (`MenuBarExtra`, `.menu` style)

```
✓ Magic Touch Enabled                ⌃⌥⌘M (user-configurable global shortcut)
  Pause                             ▸  For 15 Minutes / For 1 Hour / Until Tomorrow / Resume
  Dry Run (don't run actions)
──────────────
  Profiles                          ▸  ✓ Default   ✓ Safari   ○ Gaming      (toggle each)
  Recent                            ▸  Middle Click — 3-finger tap — 2s ago
                                       Volume Strip — 2-finger slide — 1m ago  (click → reveal rule)
──────────────
  ⚠ Accessibility permission missing…   (only when there is an issue; opens the Permissions screen)
──────────────
  Open Magic Touch…                 ⌘O
  New Rule…                         ⌘N
──────────────
  Check for Updates…
  About Magic Touch
  Quit Magic Touch                  ⌘Q
```

**As built (G1).** The status menu is still the v1.0 menu of §0.2 plus **Edit Rules… (⌘,)**; the items above are G3.

**As built (G5).** The status menu keeps the v1.0 items of §0.2 and adds **Profiles ▸** (a switch per profile, and Edit Profiles…), "Accessibility Permission Missing…" (opens Permissions) while it is missing, **Edit Rules…**, **Settings… (⌘,)** and **Gesture Cheat Sheet**. "Open Magic Touch… ⌘O" and "New Rule…" are not there (Edit Rules… and the window's ⌘N cover them). The global shortcut (Settings ▸ General) toggles Enabled; the menu does not show it.

### 9.2 Main menu (when the window is open; `.commands`)

| Menu | Items |
|---|---|
| **Magic Touch** | About Magic Touch · Check for Updates… · Settings… ⌘, (navigates to the Settings section) · Hide/Quit (standard) |
| **File** | New Rule ⌘N · New Zone ⇧⌘N · New Profile ⌥⌘N · Import Rules… ⌘O · Export Rules… ⇧⌘E · Export Selected Rules… · Close Window ⌘W |
| **Edit** | Undo/Redo · Cut/Copy/Paste (rules copy as JSON) · Duplicate ⌘D · Delete ⌫ · Select All ⌘A · Find ⌘F |
| **View** | Rules ⌘1 · Zones ⌘2 · Profiles ⌘3 · Settings ⌘4 · ─ · Show Sidebar ⌃⌘S · Show Inspector ⌥⌘I · ─ · Show Grid · Show Finger Trails · Show Velocity Vectors · Show Hovering Touches |
| **Gestures** | Enable Magic Touch ⌘E (toggle) · Dry Run Mode ⇧⌘D · ─ · Test Selected Rule ⌘T · Enable/Disable Selected Rule ⌥⌘E · Go Live (selected) · ─ · Add Starter Pack… |
| **Window** | Standard window items |
| **Help** | Magic Touch Help (opens the docs site) · Gesture Cheat Sheet (a sheet with all current rules as glyphs, which can be printed) · Release Notes · Report an Issue… (opens a GitHub issue with diagnostics attached instructions) · Open Logs |

Each command is implemented with a `FocusedValue` or the `AppCoordinator`, so menu items enable and disable correctly.

**As built (G5).**
- **Magic Touch:** About, Check for Updates…, **Settings… (⌘,)** (opens the window at Settings).
- **File:** New Rule ⌘N, New Zone ⇧⌘N, New Profile ⌥⌘N, **Import Rules… ⌘O**, **Export Rules… ⇧⌘E** and **Export Selected Rules…** ([06 §5](06-data-model.md#5-import-and-export)). Dropping a `.magictouch` file on the rules list, or opening one in Finder, imports it too.
- **Edit:** the standard items and Duplicate ⌘D; ⌫ deletes in the lists. Rules don't copy as JSON (use Export).
- **View:** Rules ⌘1, Zones ⌘2, Profiles ⌘3, Settings ⌘4, Permissions ⌘5, and the standard sidebar item. The canvas toggles stay on the Zones screen; there are no finger-trail or velocity items (no live views).
- **Gestures:** Enable Magic Touch ⌘E, Dry Run Mode ⇧⌘D, **Test Selected Rule ⌘T**, Enable/Disable Selected Rule ⌥⌘E, Go Live, Delete Selected Rules, Add Starter Pack… and Open config.json.
- **Help:** Magic Touch Help (the docs site), **Gesture Cheat Sheet ⇧⌘/**, Release Notes (GitHub releases), Report an Issue… (a new GitHub issue with a template that asks for the diagnostics zip), Open Logs and **Show Onboarding**.
- Commands that act on the selection (Duplicate, Export Selected, Test, Enable/Disable, Go Live, Delete) read the focused main window's `EditorContext` through `@FocusedValue(\.editorContext)` and are disabled when that window isn't in front; the others use the `AppCoordinator` and open the window when needed.
- **Gesture Cheat Sheet** (its own window, or a sheet): every enabled rule grouped by profile (with the scope, and "Off" for a profile that is off). Each row has a mini `TrackpadCanvas` with the rule's zone, the gesture's SF Symbol, the trigger chip and phrase ("2·↕ Right Edge", "2-finger slide on Right Edge"), → the action with its symbol, and the rule name (marked "dry run" when it is). **Copy as Text** and **Print…** (rendered in light mode). The grouping is `CheatSheet` in `RuleEditing`.

**As built (G1).** The main menu has **Magic Touch ▸ Edit Rules… (⌘,)** in place of Settings…, **File ▸ New Rule (⌘N)**, the standard Edit menu (Undo and Redo go through the editor's `UndoManager`; ⌫ deletes the selected rules in the list) and a **Rules** menu: Duplicate (⌘D), Enable, Disable (⌥⌘E), Go Live, Delete, Add Starter Pack and Open config.json. Test This Rule (⌘T) is a button in the editor. The commands read the editor state from the `AppCoordinator`. Profiles, import and export, and the remaining View and Help items are G3. G2 added **File ▸ New Zone (⇧⌘N)** and **View ▸ Rules (⌘1) / Zones (⌘2)**.

## 10. Accessibility and localization

- Every control has an accessibility label. The canvas exposes zones as accessibility elements with label, frame and rules. Live fingers are announced only when VoiceOver focus is on the canvas, as "2 fingers, in Right Edge".
- Every interaction has a full keyboard path. The zone editor supports keyboard nudging.
- Respect Reduce Motion and Reduce Transparency (glass falls back to solid).
- Put all strings in `Localizable.xcstrings`. Use no string concatenation in UI text. Use `.formatted()` for numbers and durations.
