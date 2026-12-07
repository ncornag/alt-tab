# AltTab

A small, fast window switcher for macOS. It replaces Cmd-Tab with a strip of app icons, one icon
per window, and it never shows window previews.

This is a personal project. It is not related to the
[AltTab](https://github.com/lwouis/alt-tab-macos) app by lwouis.

## What it does

- **Cmd-Tab** opens a strip in the centre of the main display, with the previous window selected.
- **Tab** / **Shift-Tab** or the **Right** / **Left** arrows move the selection while Cmd is held.
- **Release Cmd** to switch to the selected window. **Esc** closes the strip without a switch.
- The mouse works too: hover selects, click switches.
- A quick Cmd-Tab tap switches to the previous window and the strip never draws. The strip shows
  only after 100 ms.
- One tile per window, most recently used first. An app with three windows gets three tiles.
- The label under the strip is the app name, or the window title when the app has several windows.
- Tiles show the Dock badge of the app (for example, an unread count).
- Icons always use the light style, whatever the system icon style is.
- A window that belongs to a helper app shows the icon and name of the app that contains it.

It shows normal windows on the current Space, including windows of menu-bar-only apps. It does
not show minimized windows, hidden apps or apps without windows.

## Requirements

- macOS 14 or later
- Swift 6 toolchain (Xcode or the Command Line Tools)
- Accessibility permission. Screen Recording permission is not needed.

## Build and install

```sh
scripts/make-app.sh
open ~/Applications/AltTab.app
```

The script builds a release binary, makes `AltTab.app` and installs it to `~/Applications`.
On the first launch, macOS asks for the Accessibility permission. Until you grant it, Cmd-Tab
goes to the system switcher.

The app has no Dock icon. Its menu bar icon has three items: **Grant Accessibility…** (only while
the permission is missing), **Launch at login** (on by default) and **Quit AltTab**. When the app
quits, the system Cmd-Tab comes back.

### After each rebuild

The script signs the app ad hoc, so each rebuild invalidates the Accessibility permission. Reset
it and grant it again:

```sh
tccutil reset Accessibility xyz.cornaglia.nicolas.alttab
open ~/Applications/AltTab.app
```

To avoid this, sign with a stable certificate (a self-signed one is enough):

```sh
SIGN_IDENTITY="My Certificate" scripts/make-app.sh
```

## Custom icons

To replace the icon of an app in the strip, make an `Icons/` folder in the repo and add a PNG
named after the bundle id of the app before you build, for example `Icons/md.obsidian.png`.
Git ignores this folder.

## Debug

```sh
.build/release/AltTab --list
```

This prints the windows that the strip would show (window id, pid, app, label) and how long the
window list took.

## How it works

- `Sources/SwitcherCore` holds the logic with no UI: key classification, the window filter and
  the state machine of a Cmd-Tab session.
- `Sources/AltTab` holds the app: the event tap that intercepts Cmd-Tab, the strip panel and the
  window source.
- The window list comes from `CGWindowListCopyWindowInfo` on each keypress. Titles, focus and
  Dock badges use the Accessibility API on background queues with a 0.1 s timeout, so a hung app
  cannot block the switcher.

## Limits

- Single display: the strip always shows on the main display.
- No settings: the shortcut, the delay and the look are constants in the code.
- It uses two private macOS APIs: `_AXUIElementGetWindow` (to match windows to Accessibility
  elements) and IconServices (for the light icon). A macOS update can break them, and the app
  cannot go to the Mac App Store.
- There are no prebuilt releases and the app is not notarized. You must build it yourself.

## License

[MIT](LICENSE)
