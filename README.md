# Unified

**Four small macOS menu bar utilities in one tiny native app.**

Unified replaces a handful of single-purpose apps with one 270 KB menu bar app written in plain Swift and AppKit, with no dependencies:

| Module | Replaces | What it does |
|---|---|---|
| **Screen Corners** | CornerForm | Black menu bar that hides the notch, plus rounded black screen corners |
| **Tiling** | Amethyst | Automatic tiling window manager: 3 Columns, Tall and Fullscreen layouts |
| **Keep Awake** | Amphetamine | Keeps the Mac awake indefinitely, for a set time, or while an app runs |
| **Keystrokes** | Inputter | Shows what you type in a Liquid Glass bubble, for demos and recordings |

Each module can be switched on or off from the menu. Anything you turn off costs nothing.

## Footprint

Measured on the same Mac, using the same measure for every app (resident memory):

| | Disk | Memory |
|---|---|---|
| CornerForm + Amethyst + Amphetamine + Inputter | ~33 MB | ~185 MB |
| **Unified** | **0.27 MB** | **~68 MB** (about 25 MB of its own) |

Unified uses no CPU while idle. It only reacts to events: window, workspace, key and power-source notifications. It never wakes up on a timer.

## Requirements

- macOS 14 or later. Liquid Glass bubble styles need macOS 26 or later and fall back to solid colours on older versions.
- Xcode or the Swift 6 toolchain to build it.
- **Accessibility** permission, used by Tiling and Keystrokes.

## Install

```bash
git clone https://github.com/MathieuDvv/Unified.git
cd Unified
scripts/build.sh --install
```

The script builds a size-optimised release binary, wraps it in `Unified.app`, signs it, copies it to `/Applications` and launches it. Without `--install`, the app is only built into `build/`.

**Signing:** the script uses the first "Apple Development" identity in your keychain. A stable signature lets macOS remember the Accessibility permission across rebuilds. To use another identity, set `UNIFIED_SIGN_IDENTITY`. With no identity, the app is signed ad hoc, and macOS will ask for permission again after each rebuild.

On first launch, grant Accessibility access in System Settings → Privacy & Security → Accessibility. Tiling starts on its own once access is granted. To start Unified at login, turn on **Launch at Login** in its menu.

## Shortcuts

Window management uses Amethyst's defaults. `⌥⇧` is the main modifier and `⌃⌥⇧` the secondary one. Letters follow your keyboard layout (QWERTY, AZERTY, …).

### Tiling

| Shortcut | Action |
|---|---|
| `⌥⇧ Space` | Cycle layout |
| `⌥⇧ F` / `A` / `D` | 3 Columns / Tall / Fullscreen |
| `⌥⇧ J` / `K` | Focus previous / next window |
| `⌥⇧ M` | Focus the main window |
| `⌃⌥⇧ J` / `K` | Swap with previous / next window |
| `⌥⇧ Return` | Swap with the main window |
| `⌥⇧ H` / `L` | Shrink / expand the main column |
| `⌥⇧ T` | Float or unfloat the focused window |
| `⌃⌥⇧ T` | Pause or resume tiling |
| `⌥⇧ Z` | Rescan and retile |

**Mouse:** drag a window onto another to swap them. Drag any edge to resize, and the layout keeps the new size:
- **Column widths:** with 2 windows the split moves wherever you drag it; with 3 or more, the middle column does.
- **Window heights:** a stacked window keeps the height you give it, and the rest of its column shares the remaining space.
- Splits are remembered per layout and per window count. `⌥⇧ H` / `L` adjust the current split.

### Everything else

| Shortcut | Action |
|---|---|
| `⌃⌥⇧ A` | Start / stop a Keep Awake session |
| `⌃⌥⇧ I` | Turn the Keystrokes bubble on / off |
| `⌃⌥⇧ P` | Keystrokes Privacy Mode |
| `⌃⌥⇧ B` | Turn Screen Corners on / off |

### Changing a shortcut

Every shortcut has a name. Override it with `defaults`, or use `none` to disable it:

```bash
defaults write app.unified.Unified hotkeys -dict-add focus-next "ctrl+alt+right"
defaults write app.unified.Unified hotkeys -dict-add toggle-corners none
```

Then relaunch Unified.

The names are:
- `cycle-layout`, `layout-three-column`, `layout-tall`, `layout-fullscreen`
- `focus-next`, `focus-prev`, `focus-main`, `swap-next`, `swap-prev`, `swap-main`
- `shrink-main`, `expand-main`, `toggle-float`, `toggle-tiling`, `retile`
- `keep-awake`, `keystrokes-privacy`, `toggle-keystrokes`, `toggle-corners`

## Modules

### Screen Corners

- A black strip behind the menu bar makes the notch disappear.
- Four rounded corners, from 6 to 24 pt, sit just below the menu bar or at the screen edge.
- The overlays are hidden from screenshots and recordings by default.
- The menu bar text is forced to white while the black bar is on (see below).
- It works on the built-in display only.

It uses five tiny layer-backed windows and does no drawing work after they are set up.

**White menu bar text.** macOS picks the menu bar's text colour from the *wallpaper* behind it and ignores windows, so on a bright wallpaper the text would be dark on the black bar. While the black bar is on, Unified therefore shows a copy of your wallpaper with the menu bar strip painted black, and macOS switches the text to white.
- The copies are cached in `~/Library/Application Support/Unified/Wallpapers`.
- Each Space's wallpaper is handled.
- Your original comes back when you turn off **White Menu Bar Text**, the black bar or Screen Corners, or quit Unified.
- Dynamic and aerial wallpapers can't be copied, so they are left as they are.

### Tiling

- Windows are tiled automatically on every screen and every Space.
- **3 Columns:** the main window sits in the middle and the others alternate left and right.
- **Tall:** the main window is on the left and the others are stacked on the right.
- **Fullscreen:** every window fills the screen.
- Dialogs and windows that can't be resized float automatically, and you can mark whole apps to always float.
- You can set the gap between windows and choose whether new windows become the main one.

### Keep Awake

- **Sessions:** indefinite, 15 minutes to 8 hours, or until a chosen app quits.
- **Options:** allow the display to sleep, end the session on low battery (10, 20 or 30%), start a session at launch.
- **Menu bar icon:** turns into a cup while a session is active.

It uses a single power assertion, the same mechanism as `caffeinate`.

### Keystrokes

Shows keys in a capsule at Dock level, beside the Dock or just above it:

- **Shortcuts:** `Command ⌘ + Shift ⇧ + K`.
- **Special keys:** `Return ⏎`, `Backspace ⌫`, arrows and so on replace the bubble instead of piling up.
- **Typing:** plain text builds up, limited to the last 12 to 45 characters.
- **Appearance:** styles Classic, Tinted, Flat, Clear and System (Liquid Glass); light, dark or system theme; four sizes; three positions.
- **Privacy:**
  - Nothing is stored or logged.
  - Nothing is shown while a password field has focus, in native apps and on web pages.
  - Privacy Mode pauses everything.

It is off by default; turn it on from the menu or with `⌃⌥⇧ I`.

## Settings

Everything is saved under the `app.unified.Unified` preferences domain. Each setting can be changed from the menu, or from a terminal:

```bash
defaults read app.unified.Unified
defaults write app.unified.Unified corners.radius -float 14
```

All settings are declared in one place: [`Sources/Unified/Core/Settings.swift`](Sources/Unified/Core/Settings.swift).

### Debug log

To diagnose odd behaviour, turn on the debug log and relaunch Unified:

```bash
defaults write app.unified.Unified debug -bool true
```

It writes timestamped Space changes, app activations, window moves and overlay rebuilds to `~/Library/Logs/Unified.log`. It never records keystrokes. Turn it off with `defaults delete app.unified.Unified debug`.

### Tiling and Spaces

Unified only moves windows on the Space being shown, and it waits for a Space swipe to finish before re-tiling. Moving a window on another Space would make macOS jump there.

If macOS still pulls you back to another Space on its own, an app with a hidden window on every Space is usually the cause. With *System Settings → Desktop & Dock → "When switching to an application, switch to a Space with open windows for the application"* on, macOS follows that app to its main window.

## Architecture

```
Sources/Unified/
├── main.swift                    App entry point (menu bar only, no Dock icon)
├── App/
│   ├── AppDelegate.swift         Module registry, status menu, module toggle shortcuts
│   ├── Module.swift              The Module protocol
│   └── MenuItems.swift           Menu items that run closures
├── Core/                         Services shared by every module
│   ├── Settings.swift            Typed UserDefaults preferences
│   ├── Hotkeys.swift             Carbon global hotkeys, keyboard-layout aware
│   ├── KeyMonitor.swift          Listen-only keyboard event tap
│   └── Accessibility.swift       AX helpers, permission flow, coordinate flipping
└── Modules/
    ├── ScreenCorners/            Menu bar fill + corner overlays
    ├── Tiling/
    │   ├── WindowTracker.swift   Event-driven window list (one AXObserver per app)
    │   ├── Layouts.swift         Layout protocol + 3 Columns / Tall / Fullscreen
    │   └── TilingModule.swift    Ordering, placement, commands, mouse swap/resize
    ├── KeepAwake/                IOPM power assertion sessions
    └── Keystrokes/
        ├── KeyFormatter.swift    Key presses -> bubble text (pure, testable)
        ├── KeystrokeBubble.swift Capsule panel, Liquid Glass, animations
        └── KeystrokesModule.swift
```

### Adding a module

1. Create `Modules/<Name>/<Name>Module.swift` and implement `Module`:

   ```swift
   final class ClipboardModule: Module {
       let id = "clipboard"            // used for settings keys
       let title = "Clipboard"         // menu section title
       func start() { /* subscribe to events */ }
       func stop()  { /* undo everything start() did */ }
       func menuItems() -> [NSMenuItem] { [ActionItem("Clear") { /* ... */ }] }
   }
   ```

2. Add it to `AppDelegate.modules`.

That gives the module a menu section, an Enabled toggle and a remembered on/off state. Optionally:
- **Shortcuts:** set `toggleHotkey` for an on/off shortcut, or register named shortcuts with `HotkeyCenter.shared.register(named:default:)`.
- **Menu bar icon:** return an SF Symbol from `statusSymbol`, and call `statusChanged()` when it changes.
- **Settings:** add them to `Prefs`.

### Adding a layout

Implement `Layout.frames(count:in:ratio:)` and append the layout to `allLayouts`. It then appears in the menu and in the layout cycle.

### Design rules

- **Event driven:** no polling loops and no timers while idle.
- **No dependencies:** AppKit, Carbon hotkeys, the Accessibility API and IOKit only.
- **Off means off:** a stopped module releases every observer, event tap, hotkey and window it created.
- **Cheap overlays:** solid-colour layers and reused panels, never full-screen bitmaps.

## License

[MIT](LICENSE)
