# CleanSpace

A macOS desktop workspace that replaces the cluttered Finder desktop with a calm, native surface. It runs as a Universal app on Intel and Apple Silicon, on macOS 14 Sonoma or later.

## What it does

- **Desktop layer.** One full-screen glass layer per display. It sits above the wallpaper and below every window, showing a clock, Workspaces, Recent items and an Inbox.
- **Clean desktop.** Moves loose Desktop files into `~/Documents/CleanSpace/<Category>` using editable rules. You can undo the last clean.
- **Workspaces.** Opens a set of apps and links in one click and can hide everything else.
- **Recent.** Shows running apps and recently used files (from Spotlight).
- **Inbox tray.** Lists files that arrived in Desktop or Downloads in the last 7 days.
- **Finder icons toggle.** Hides Finder's own desktop icons so CleanSpace replaces them.
- **Licensing.** A 14-day trial plus license-key activation, with a pluggable validator.
- **Menu bar app.** There is no Dock icon. Controls and Settings open from the menu bar.

## Build

```bash
swift build                 # debug, native arch
swift run CleanSpace        # run from terminal
scripts/build-app.sh        # Universal build/CleanSpace.app (ad-hoc signed)
```

Full Xcode isn't required. To edit in Xcode, open `Package.swift`.

## Layout

```
Sources/CleanSpace/
  App/          entry point, AppDelegate, settings model
  Desktop/      desktop-level windows + SwiftUI panels
  Workspaces/   model, JSON store, launcher
  Cleanup/      rules + DesktopCleaner (with undo)
  Files/        Inbox monitor, recent apps/files
  System/       Finder desktop-icon toggle
  Licensing/    trial + license validation
  UI/           menu bar + Settings
scripts/build-app.sh
```

## Distribution (direct sales, not the App Store)

The app is **not sandboxed**, because hiding Finder icons and managing other apps' windows need that. Before you ship:

1. Sign it with a Developer ID: `SIGN_ID="Developer ID Application: …" scripts/build-app.sh`
2. Notarize it with `xcrun notarytool submit … --wait`, then run `xcrun stapler staple`.
3. Replace `OfflineFormatValidator` with a real license provider.
4. Add auto-updates (Sparkle) and an app icon (`Assets/AppIcon.icns`).

## Roadmap

- Restore window positions per workspace (needs Accessibility permission)
- Global hotkey and quick search on the desktop
- Scheduled or automatic cleanup and "older than N days" rules
- Desktop widgets: notes, calendar, to-dos
- Separate layouts per display and per Space
