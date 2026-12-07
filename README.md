# CleanSpace

CleanSpace takes over the Mac's desktop. It replaces the Finder desktop, the macOS Dock and Launchpad with a home screen of widgets, its own Dock and an app drawer. It runs as a Universal app on Intel and Apple Silicon, on macOS 14 Sonoma or later.

## What it does

- **Styles.** Each Style is a complete environment: wallpaper, widget look, font, headline, widget layout, Dock shape and apps, menu bar, and paused apps. Switch from the Dock's Styles button (a strip of live previews: click, 1–9, or ← → Return), the menu bar, or right-click the desktop. Everything is drawn by CleanSpace, so a switch is one animated crossfade.
  - **Minimal:** a dusk lake wallpaper, a big weekday headline, frosted corner widgets and a taskbar Dock.
  - **Focus:** a Pomodoro timer and today's tasks. The Dock auto-hides and messaging apps are paused.
  - **Media:** a dark, cinematic look with Now Playing (Spotify/Music) and media apps in the Dock.
  - **Gaming:** a neon grid, a game library (games + Steam/GeForce NOW/Epic…) and system stats.
  - **Work:** a bright look with a full widget layout.
  - Duplicate any Style and change everything in Settings ▸ Styles, including your own wallpaper image.

- **Setup wizard.** On first launch it walks through the Dock, the desktop, permissions and starter widgets. You can run it again from the menu bar.
- **Full takeover that can be undone.** CleanSpace hides the macOS Dock, Finder's desktop icons and Apple's desktop widgets. It also turns off "click wallpaper to reveal desktop" and auto-hides the menu bar where a Style asks for it. Your original settings are backed up and restored when you quit or turn takeover off.
- **Dock.** Grows out of the bottom edge of the screen: search, then Finder and the Style's apps, then other open apps in a smaller group, then battery and clock. Maximized and snapped windows stop above it (needs Accessibility). Over a full-screen app it hides and slides up when the pointer reaches the bottom edge; the macOS Dock, which macOS still shows over full-screen apps, is moved to the left edge, small, while takeover is on. The free space on each side of the Dock shows the menus (File, Edit…) of the window snapped above it, in a compact menu-like tile; menus open inside that space and never cover a window (Settings ▸ Dock, needs Accessibility). Each Style starts with its own apps, picked from your Dock: Focus drops chat, games and media, Media keeps the music and video apps, and Gaming keeps the games.
- **Command bar.** Press ⌥Space (configurable) to search apps (including Chrome web apps), files (Spotlight), switch Styles, run actions, open Workspaces and websites, or search Google. Apps you use in the current Style rank first.
  - Drag apps to pin or reorder them. Drop a file on an app to open it there.
  - Icons magnify on hover, and the right-click menu has Keep/Remove/Hide/Quit.
- **Home screen.** Widgets sit on a grid that snaps into place.
  - Right-click the desktop and choose **Edit Home Screen** to drag, resize, configure, tint or remove widgets, or to add new ones.
  - Widget styles: Glass, Dark or Light.
- **Widgets:**
  - Clock, with any time zone
  - Weather, from Open-Meteo (no API key needed)
  - Calendar and Reminders, from EventKit
  - System: CPU, memory, disk, battery and network
  - Note and To-Do
  - Workspaces, Recent and Inbox
  - Focus Timer (Pomodoro), Now Playing and Games
- **App drawer.** Shows every installed app grouped by category, with search. Press Enter to launch the top match.
- **Workspaces.** Opens a set of apps and links in one click, can hide everything else, and restores saved window positions (needs Accessibility permission).
- **Clean desktop.** Moves loose Desktop files into `~/Documents/CleanSpace/<Category>` using rules, with undo.
- **Licensing.** A 14-day trial plus license-key activation, with a pluggable validator.

## Build

```bash
scripts/build-app.sh        # Universal build/CleanSpace.app (ad-hoc signed)
scripts/test.sh             # unit tests (works with Command Line Tools only)
scripts/snapshot.sh         # render every Style to build/snapshots/*.png (+ contact sheet)
scripts/make-dev-cert.sh    # once: stable signing identity so permissions survive rebuilds
swift build                 # quick debug build
```

`scripts/snapshot.sh` runs the app with `--snapshot` against a throwaway data folder. It never touches your layouts, defaults or macOS settings. Useful flags: `--from-user` (start from a read-only copy of your real layouts), `--styles minimal,focus`, `--sizes 1728x1117`, `--picker`. Each line reports the grid and any widget outside it. Blur materials render as flat gray in snapshots.

Logs: `log stream --predicate 'subsystem == "app.cleanspace.CleanSpace"' --level info`, or Settings ▸ Diagnostics.

Run the `.app` bundle rather than `swift run`. EventKit needs the bundle's Info.plist usage descriptions.

## Emergency restore

While takeover is on, a watchdog helper (`CleanSpace --watchdog <pid>`, started by the app, nothing installed) restores the Dock, Finder icons, widgets and menu bar if CleanSpace crashes or is force-quit. If even that fails, restore by hand:

```bash
defaults delete com.apple.dock autohide-delay; defaults delete com.apple.dock autohide-time-modifier; defaults write com.apple.dock orientation bottom; defaults delete com.apple.dock tilesize; defaults write com.apple.finder CreateDesktop -bool true; defaults delete -g _HIHideMenuBar; defaults write com.apple.WindowManager StandardHideWidgets -bool false; defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool true; killall Dock Finder WindowManager
```

## Layout

```
Sources/CleanSpace/
  App/          entry point, AppDelegate, AppState, settings
  Styles/       Style model + presets, wallpapers, picker strip, FocusGuard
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
  Licensing/    trial + license validation
  UI/           menu bar + Settings tabs
```

## Distribution (direct sales, not the App Store)

The app is **not sandboxed**, because changing Dock/Finder preferences and moving other apps' windows need that. Before you ship:

1. Sign it with a Developer ID: `SIGN_ID="Developer ID Application: …" scripts/build-app.sh`
2. Notarize it with `xcrun notarytool submit … --wait`, then run `xcrun stapler staple`.
3. Replace `OfflineFormatValidator` with a real license provider.
4. Add auto-updates (Sparkle) and an app icon (`Assets/AppIcon.icns`).

macOS ties permissions (Accessibility, Calendar) to the code signature. An ad-hoc signed build gets a new identity every time it's rebuilt, so during development you may have to grant them again.

## Known limits

- Without Accessibility permission, maximized windows can extend under the CleanSpace Dock, and the app menu strip stays hidden.
- macOS has no setting to stop its own Dock from appearing over full-screen apps, so CleanSpace moves it to the left edge instead of turning it off.
- The app menu strip reads menus through Accessibility. Menus an app fills only when they open (Open Recent, some Electron apps) can show up empty.
- The Dock has no badges or window previews. Those need private APIs or Screen Recording permission.
- The Dock and widgets appear on the primary display only.

## Roadmap

- Automatic Style switching (by time of day or by app)
- Global hotkey for the app drawer and search
- Dock auto-hide, Dock on a side edge, folder stacks
- Scheduled cleanup, "older than N days" rules
