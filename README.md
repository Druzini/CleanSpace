<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

# CleanSpace

A home screen for your Mac. CleanSpace replaces the Finder desktop, the Dock and Launchpad with widgets around a wallpaper, its own Dock and a small app window, and gives everything back when you quit.

Free and open source. macOS 14 Sonoma or later, Intel and Apple Silicon.

![The Minimal style](docs/images/minimal.jpg)

| | |
|---|---|
| ![The Focus style](docs/images/focus.jpg) | ![The Media style](docs/images/media.jpg) |

## What it does

- **Builds a desktop around you.** The setup looks at which apps you use and suggests a wallpaper, widgets and a Dock. That stays on your Mac.
- **Styles.** Each one is a whole desktop: wallpaper, colors, widgets, Dock apps and menu bar. Switch by hand, by time of day, when a display is connected, or with a macOS Focus. Share one as a `.cleanstyle` file.
- **Layouts that respect the photo.** Widgets go to the quiet parts of the picture and take their colors from it.
- **Widgets.** Clock, weather, calendar, reminders, to-do, notes, focus timer, now playing, system, games, recent files, workspaces, Gmail, Google Tasks and Drive.
- **Dock, command bar and workspaces.** ⌥Space searches apps, files and actions. A workspace reopens a set of apps, tabs and window positions.
- **Easy to undo.** Quitting, or **Restore macOS** in the menu bar, brings back your own Dock, desktop and wallpaper. A watchdog does the same if the app crashes.

## Install

There is no notarized download, so building it yourself is the surest way. You need Apple's Command Line Tools (`xcode-select --install`), not the whole of Xcode.

```bash
git clone https://github.com/Druzini/CleanSpace.git
cd CleanSpace
ARCHS="$(uname -m)" scripts/build-app.sh    # a few minutes the first time
open build/CleanSpace.app
```

If someone gives you a built copy, macOS blocks it the first time because it isn't notarized. Only if you trust where it came from, allow it in System Settings ▸ Privacy & Security ▸ Open Anyway.

## Privacy

There are no analytics and no CleanSpace server. The app talks to Open-Meteo for weather, to Apple's iTunes Search for album covers (can be turned off), and to Google only if you sign in. Permissions are optional, and Settings ▸ Permissions says what each one is for.

**Google sign-in** needs an OAuth client, which isn't part of this repository. To use it in your own build, see [Config/README.md](Config/README.md).

## Emergency restore

While takeover is on, a watchdog helper (`CleanSpace --watchdog <pid>`, started by the app, nothing installed) restores the Dock, Finder icons, widgets and menu bar if CleanSpace crashes or is force-quit. If even that fails, restore by hand:

```bash
defaults delete com.apple.dock autohide-delay; defaults delete com.apple.dock autohide-time-modifier; defaults write com.apple.dock orientation bottom; defaults delete com.apple.dock tilesize; defaults write com.apple.finder CreateDesktop -bool true; defaults delete -g _HIHideMenuBar; defaults write com.apple.WindowManager StandardHideWidgets -bool false; defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool true; killall Dock Finder WindowManager
```

## Develop

```bash
scripts/build-app.sh        # a Universal app, for Intel and Apple Silicon
scripts/test.sh             # unit tests (Command Line Tools are enough)
scripts/snapshot.sh         # draws every style to build/snapshots, without touching your setup
scripts/make-dev-cert.sh    # once: a stable signature, so permissions survive rebuilds
scripts/make-dmg.sh         # packs build/CleanSpace.app
```

Run the `.app`, not `swift run`: calendar and location need the bundle's Info.plist. Logs are in Settings ▸ Diagnostics.

Want to help? Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## Layout

```
Sources/CleanSpace/
  App/          entry point, AppDelegate, AppState, settings
  Styles/       Style model + presets, wallpapers, picker strip, FocusGuard
  Assembly/     usage profile and suggested desktops
  Command/      command bar
  Google/       Google sign-in and APIs
  Setup/        first-run wizard, Settings window
  System/       takeover (Dock/Finder prefs with backup + restore)
  Dock/         Dock model + panel
  Home/         widget grid model, home screen, edit mode, gallery
  Widgets/      clock, weather, calendar/reminders, system, notes/to-do
  Drawer/       app catalog + drawer
  Desktop/      desktop-level windows, shared panels
  Workspaces/   workspaces, window layouts
  Cleanup/      rules + DesktopCleaner
  Files/        Inbox monitor, recent apps/files
  UI/           menu bar + Settings tabs
```

## Known limits

- Without Accessibility permission, maximized windows can extend under the CleanSpace Dock, and the app menu strip stays hidden.
- macOS has no setting to stop its own Dock from appearing over full-screen apps, so CleanSpace moves it to the left edge instead of turning it off.
- The app menu strip reads menus through Accessibility. Menus an app fills only when they open (Open Recent, some Electron apps) can show up empty.
- The Dock has no badges or window previews. Those need private APIs or Screen Recording permission.
- The Dock and widgets appear on the primary display only.

## Ideas for later

- Dock on every display, folder stacks, badges
- More languages
- Widgets made by others
- Describing the desktop you want in words, with Claude

## License

CleanSpace is free software under the [GNU General Public License v3.0](LICENSE). You can use, change and share it; if you share a changed version, its source must be open under the same license.

The photos in `Assets/Wallpapers` (also seen in `docs/images`) belong to their photographers and come under the [Unsplash License](https://unsplash.com/license), not the GPL. The credits are in the file names and in Settings ▸ About. App names and icons belong to their owners; CleanSpace isn't affiliated with Apple, Google or any other company whose app it shows.
