<!--suppress HtmlDeprecatedAttribute -->
<p align="center">
  <img src="Docs/AppIcon.png" width="144" height="144" alt="CmdTab app icon">
</p>

<h1 align="center">CmdTab</h1>

<p align="center">
  CmdTab restores minimized windows when you switch apps with ⌘Tab. If no window appears, it asks the app to reopen using <code>open -a</code>. It lives in the menu bar and runs on macOS 27.0 or later. It uses Swift, AppKit, and ApplicationServices with no third-party dependencies.
</p>

<p align="center">
  <a href="https://github.com/gonejack/cmdtab/releases/latest"><img src="https://img.shields.io/github/v/release/gonejack/cmdtab?style=flat-square" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-27.0%2B-black?style=flat-square&amp;logo=apple" alt="macOS 27.0 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square" alt="Apple Silicon (arm64)">
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

## Screenshots

<p align="center">
  <img src="Docs/settings-general.png" width="372" alt="General settings with language, open at login, menu bar visibility, status, pause, and quit controls.">
  <img src="Docs/settings-switching.png" width="372" alt="Window Switching settings with window restoration, reopening, cross-display movement, minimization, and shortcuts.">
</p>

## Features

- Restores minimized windows when you switch apps with **⌘Tab**
- Restores all minimized windows by default, or only one when no window is visible
- Asks an app with no visible window to reopen using `open -a`
- Optionally checks other Spaces on the pointer’s display before moving a window from another display on **⌘Tab**
- Optional **Switch apps when no windows remain** focuses the most recently used app with a visible window on the current display
- Optional **Minimize the previous app’s windows** when switching away
- Switch between the current app’s windows across Spaces on the same display with **⌘`**
- Minimizes all windows of the current app with **⇧⌘M**
- Lives in the menu bar with no Dock icon; pause, resume, or quit from the menu
- Optional launch at login and menu bar icon visibility
- Follows the macOS language preference order, supports English and Simplified Chinese, and falls back to English
- Built with Swift, AppKit, and ApplicationServices with no third-party dependencies

## Download and install

1. Open the [latest release](https://github.com/gonejack/cmdtab/releases/latest).
2. Download the Apple silicon `.zip` file.
3. Unzip it, then drag `CmdTab.app` into your **Applications** folder.
4. Open CmdTab from Applications. If macOS shows a security warning, see the next section.

## If macOS blocks the app

CmdTab is signed locally and has not been notarized by Apple. On first launch, macOS may say it cannot verify the developer.

The exact steps depend on your macOS version. After allowing the app once, you can open it normally.

### Option 1: Use Terminal (recommended)

If you are comfortable using Terminal, this is the quickest way to clear the warning:

```sh
xattr -dr com.apple.quarantine /path/to/CmdTab.app
```

Replace the path if the app is somewhere else, then open the app normally.

### Option 2: Allow in System Settings

1. Try to open `CmdTab.app` in Applications, then dismiss the warning.
2. Open **System Settings › Privacy & Security**.
3. Scroll down to **Security**.
4. Next to the message about CmdTab, click **Open Anyway**. Authenticate if prompted and confirm that you want to open the app.

### Option 3: Clone and build from source

With Xcode or the Command Line Tools installed, you can build and launch CmdTab directly from Terminal:

```sh
git clone https://github.com/gonejack/cmdtab.git
cd cmdtab
./build.sh
open build/CmdTab.app
```

This builds and opens `build/CmdTab.app`. See [Build and test](#build-and-test) for more options.

> If `swiftc` is not available, install the command line tools first with `xcode-select --install`.

## Usage

1. Open `CmdTab.app`. CmdTab has no Dock icon; click the menu bar icon. If you hide the menu bar icon, open CmdTab again to return to Settings.
2. On first launch, click **Open Accessibility…** and enable CmdTab in **System Settings › Privacy & Security › Accessibility**. On macOS 27.3 or later, you can grant access to individual apps. CmdTab checks access every three seconds and retries automatically.
3. Switch apps with **⌘Tab**. CmdTab restores minimized windows after the destination app comes forward.
4. Use the menu bar icon to pause, resume, or quit, or choose **Settings…**.
5. Press **⌘W** to close the Settings window; CmdTab keeps running in the background.

### If you can’t add or enable CmdTab

If you can’t add CmdTab to the Accessibility list after an update or rebuild, or CmdTab still asks for access after you enable it, quit CmdTab. In **System Settings › Privacy & Security › Accessibility**, remove the old entry, then add and enable the new app.

If the problem persists, quit CmdTab and run this command in Terminal to reset Accessibility permissions for CmdTab only.

```sh
tccutil reset Accessibility local.cmdtab.CmdTab
```

Reopen the new `CmdTab.app`, click **Open Accessibility…**, and grant access again in System Settings.

### Window recovery

When you release ⌘, CmdTab waits for the active app to settle and tries to restore or raise existing windows. If none appear, it passes the running app’s full path to `/usr/bin/open -a`. Finder, iTerm2, DingTalk, and other apps use the same logic. Each app decides whether to show its main window, create a window, or ignore the request. CmdTab sends at most one request per process every two seconds.

### Shortcuts

- **⌘Tab** switches apps and restores all minimized windows by default. Turn off **Restore all minimized windows** to restore a single window only when none are visible. Turn off **Open a window if none are visible** to skip the `open -a` request.
- **Bring a window to this display if needed** is off by default. When enabled, CmdTab uses the display the pointer was on when you first pressed **⌘Tab**. If any part of the app’s window is visible there, the layout stays unchanged. If a window is in another Space on that display, CmdTab switches to that Space. Only when no Space on the display has a window for the app does CmdTab move the frontmost visible window from another display and center it.
  - If the display is showing a full-screen app, macOS may place the incoming window on a regular desktop. CmdTab switches to that desktop and focuses the window.
  - Each time you switch away from an app with **⌘Tab**, CmdTab remembers the size of each visible window on its display. Resize a window and switch away to update its size. Cancelling the switch or switching into an app leaves its records unchanged.
  - When a window returns to a display, CmdTab restores its last size there, limited to the available space. With no record, width and height scale independently to preserve the same share of the available space. Windows of the same app have separate records. Windows that stay open retain their sizes across CmdTab restarts.
- **⌘`** opens the current app’s window list, including windows in other Spaces on the focused window’s display. Selecting a window marked **Other Space** switches to its Space. Hold Shift to reverse direction, release ⌘ to select, or press Esc to cancel. Turn off **Show the current app’s window list** to use the system’s window cycling instead.
- **⇧⌘M** minimizes all windows of the current app.
- **⌘W** closes the CmdTab settings window and leaves the app running in the background.
- Turn on **Minimize the previous app’s windows** to minimize the windows of the app you switch away from. When **Restore all minimized windows** is on, all visible windows are minimized; otherwise only the focused window is.
- **Switch apps when no windows remain** is off by default. When enabled, minimizing or closing an app’s last window on the current display with ⌘W activates the most recently used app with a visible window on that display. The original app normally comes second in ⌘Tab if it’s still running. Closing just a tab, leaving another window on the same display, or having no eligible destination keeps focus where it is.

### Settings

Click the menu bar icon and choose **Settings…**, or open CmdTab again to bring up Settings. Use **General** for language, launch at login, menu bar visibility, and Accessibility access. Use **Window Switching** to configure window restoration, reopening, cross-display movement, minimization, and shortcuts.

**Language** defaults to **Follow System**. Choose **Follow System**, **简体中文**, or **English** in **Settings → General → Language**. Changes take effect immediately and persist across launches. CmdTab falls back to English if neither language is in your preferred languages list.

**Open at login** is off by default. Move the app to Applications and open it from there before enabling it.

### Menu bar

The menu bar icon shows the current status, and the menu lets you toggle window options, pause or resume, open Settings, or quit.

- **Running**: the overlapping-windows icon is shown and shortcuts are active.
- **Paused**: the pause icon is shown and shortcuts are paused until you choose **Resume**.
- **Accessibility access required**: the warning icon is shown and CmdTab cannot read or move windows until access is granted.
- **Access granted for some apps only** (macOS 27.3 or later): CmdTab can control only the apps allowed in Accessibility settings.
- **Keyboard shortcuts unavailable**: the keyboard event listener is not active.

The menu also includes **Restore all minimized windows** and **Open a window if none are visible**, **Pause** or **Resume**, **Settings…** (⌘,), **About CmdTab**, and **Quit CmdTab** (⌘Q).

## Requirements

- macOS 27.0 or later
- Apple Silicon (arm64)
- Xcode or the Command Line Tools with the macOS 27.3 SDK or later (only needed to build from source)

## Known limitations

- CmdTab is signed locally and is not notarized by Apple, so the first launch may show a security warning; see the steps above.
- Accessibility access is required to detect shortcuts and restore or minimize windows. Some apps may not expose their windows to CmdTab.
- CmdTab prefers the enabled **Switch to Desktop N** shortcuts under **System Settings → Keyboard → Keyboard Shortcuts → Mission Control**. It respects custom key assignments and leaves your system shortcuts unchanged.
- Full-screen and split-view Spaces have no desktop number. For those Spaces and desktops without an enabled direct shortcut, CmdTab uses the shortcuts for moving left and right a Space (⌃← and ⌃→ by default). Only these relative shortcuts require briefly moving the pointer to the target display and back when it is on another display.
- Press **⌘`** again during a Space animation to continue cycling from your last selection. Once macOS confirms the Space change, CmdTab continues to the most recently selected window.
- Before switching desktops with **⌘Tab**, CmdTab tries to raise the selected window if another app covers it on the destination desktop. On arrival it checks keyboard focus and window order.
- To focus a specific window, CmdTab can send a synthetic mouse-down and mouse-up pair by window ID outside its content area. Identifying Spaces and focusing a specific window use private macOS APIs that may change with system updates. When macOS omits a window’s title on another Space, the list shows a numbered untitled window.
- Each app decides whether `open -a` shows its main window, creates a new window, or ignores the request.
- Launch at login requires moving the app to Applications and opening it from there before enabling the option.

## Uninstall

1. Quit CmdTab from its menu.
2. Remove any CmdTab entry from **System Settings › Privacy & Security › Accessibility**.
3. Remove any CmdTab entry from **System Settings › General › Login Items & Extensions** (called **Login Items** on older macOS versions).
4. Delete `CmdTab.app` from Applications.
5. Optionally remove the saved preferences, which macOS does not delete automatically:

```sh
defaults delete local.cmdtab.CmdTab
```

This removes `~/Library/Preferences/local.cmdtab.CmdTab.plist`, which stores your preferences, language choice, and window sizes.

## Build and test

Install Xcode or the Command Line Tools with the macOS 27.3 SDK or later. Run these commands from the project root.

```sh
./build.sh          # Build and locally sign build/CmdTab.app for this Mac
./build.sh --test   # Run tests for switching timing, window detection, command arguments, and translations
```

Then run `open build/CmdTab.app` to launch the app. The build regenerates `Resources/CmdTab.icns` from `Support/DrawIcon.swift` when needed.

Tests do not require Accessibility access or interact with running apps. For manual checks, keep the target app running and try switching to it with a visible window, all windows minimized, and the last window closed.

The build uses an ad hoc signature by default and has no Apple notarization. Set `SIGN_IDENTITY` to use a signing certificate. If access stops working after a rebuild, see [If you can’t add or enable CmdTab](#if-you-cant-add-or-enable-cmdtab). For launch at login, move the app to Applications and open it from there before enabling the option.

## Credits and license

Inspired by [TabLift 0014c7f](https://github.com/turtle-key/TabLift/tree/0014c7faed855a8c29d91649673e3298eda4c39e) © Mihai-Eduard Ghețu. [AGPL-3.0](LICENSE).
