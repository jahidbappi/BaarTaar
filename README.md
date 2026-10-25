# BaarTaar

A personal menu bar organizer for macOS — hide the clutter, keep what matters, and make the bar yours.

## Features

- **Hidden & Always Hidden sections.** Everything left of the `‹` divider hides when you click the BaarTaar icon; ⌥-click (or "Show Everything") also reveals the Always Hidden section.
- **Reveal your way.** Click or hover over empty menu bar space, scroll/swipe down on the bar, or use a global shortcut.
- **Smart auto-hide.** Hides again after a delay — paused while the pointer is in the menu bar or a menu is open — or when you click elsewhere.
- **Search the menu bar** (`⌃⌥⌘Space`). Find any item, even hidden ones, and open it with ↩.
- **Drag-and-drop Layout editor.** Move items between sections from Settings; BaarTaar performs the ⌘-drag for you.
- **Make it yours.** Seven icon styles, four divider styles, solid or gradient tints with presets, full-width or "islands" shapes, borders, shadows, and adjustable item spacing.
- Launch at login, rebindable shortcuts, real item icons (with Screen Recording).

## Build & run

Requires macOS 14+ and the Xcode Command Line Tools.

To restore from this private GitHub repository, use an account that has access:

```sh
gh repo clone jahidbappi/BaarTaar
cd BaarTaar
```

The repository includes the complete source, app icon and build scripts. Generated `.build/`
and `build/` directories and personal macOS settings are recreated locally. The Swift package
uses system frameworks and has no external package dependencies.

```sh
./build.sh            # builds build/BaarTaar.app
./build.sh run        # builds and (re)launches it
./build.sh install    # builds, copies to /Applications, launches
```

Then grant **Accessibility** in BaarTaar → Settings → Permissions. The app is ad-hoc signed, so macOS asks again after every rebuild — remove the old entry in System Settings → Privacy & Security → Accessibility and re-add it.

## How it hides items

- **macOS 14–26:** a divider grows to 10 000 pt, pushing everything to its left off screen (the classic technique).
- **macOS 27+:** menu bar items are drawn by the system's `MenuBarAgent`, which tucks the leftmost items behind its own **»** button when space runs out. BaarTaar's divider becomes a spacer sized — against the live layout — to fill exactly the space the hidden items used, so macOS overflows them. Hidden items stay reachable through **»** and BaarTaar's Search. Accessibility is needed here to measure the layout.

If a macOS update changes menu bar behaviour, run the built-in diagnostics:

```sh
build/BaarTaar.app/Contents/MacOS/BaarTaar --diagnose
```

It cycles through each state and prints what is on screen, then restores everything.

## Project layout

```
Sources/BaarTaar/
  App/        entry point and app delegate
  Core/       sections & spacer fitting, item discovery, ⌘-drag mover, hotkeys, prefs, diagnostics
  Features/   search panel, menu bar appearance, spacing/login/permissions
  Settings/   SwiftUI settings window and panes
scripts/      app icon generator
```
