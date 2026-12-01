# HideMenu

A small macOS menu bar app that hides and shows menu bar icons, inspired by [Hidden Bar](https://github.com/consolelabs/hidden).

![HideMenu demo](docs/demo.gif)

*Illustration generated from code (`docs/make_demo.swift`), not a real screen recording.*

## How it works

- **macOS 27+**: macOS ejects an oversized status item, so the usual "stretch a separator" trick no longer works. HideMenu instead asks macOS (through the private `MenuBarClientCore` framework, via the shim in `Sources/CShim`) to show only an allow-list of apps. Apps you hide are left off the list. The restriction is released automatically when HideMenu quits.
- **macOS 26 and earlier**: a dot separator is stretched to push icons on its left off the bar. ⌘-drag icons to the left of the dot to hide them.

## Usage

- Left-click the toggle icon to hide / show.
- Right-click for:
  - **Hidden apps / Shown apps** (macOS 27): choose which apps' icons are hidden. The lists include every running app, including ones with no menu bar icon.
  - **Auto-hide**: hide again after a delay.
  - **Icon**: choose the toggle icon design.
  - **Launch at Login**, **Quit**.

## Build and install

To make a DMG: `./make_dmg.sh` creates `build/HideMenu.dmg`. Open it and drag HideMenu to Applications. The app is ad-hoc signed, not notarized, so on first launch macOS may block it: right-click the app → Open, or allow it in System Settings → Privacy & Security.

Or build and copy directly:

```
./build_app.sh
cp -R build/HideMenu.app /Applications/
open /Applications/HideMenu.app
```

Requires Swift 5.9+ and macOS 13+.

## Notes and limits

- Run it from `/Applications`. Hidden Bar reports that macOS ignores the allow-list for apps outside an Applications folder and hides them anyway.
- No special permissions are needed.
- Hiding is per app, not per icon. macOS system items (clock, Wi-Fi, Bluetooth, keyboard language) cannot be hidden by HideMenu; use System Settings → Control Center for those.
- The macOS 27 mode relies on a private Apple API and may break in a future macOS update.
- The macOS 26-and-earlier mode is untested.

## Credits

The native-visibility bridge (`Sources/CShim`) and the approach for macOS 27 come from [Hidden Bar](https://github.com/consolelabs/hidden), MIT licensed. See [LICENSE-HiddenBar](LICENSE-HiddenBar).
