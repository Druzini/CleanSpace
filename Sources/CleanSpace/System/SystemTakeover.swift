import Foundation

/// Applies and reverts the macOS changes CleanSpace needs to own the screen:
/// hiding the system Dock and Finder's desktop icons.
///
/// The user's original values are backed up once, before the first change, and
/// written back when CleanSpace quits or takeover is turned off. A crash leaves
/// the backup in place, so the next launch/quit still restores correctly.
@MainActor
final class SystemTakeover: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var hideDock: Bool
    @Published private(set) var hideFinderIcons: Bool

    /// Called after anything changes, so the app can show/hide its own Dock.
    var onChange: (() -> Void)?

    private let defaults = AppEnvironment.defaults

    init() {
        defaults.register(defaults: [Keys.hideDock: true, Keys.hideFinder: true])
        isEnabled = defaults.bool(forKey: Keys.enabled)
        hideDock = defaults.bool(forKey: Keys.hideDock)
        hideFinderIcons = defaults.bool(forKey: Keys.hideFinder)
    }

    /// True while macOS settings are changed and not yet restored.
    var hasPendingBackup: Bool {
        defaults.synchronize()
        return defaults.data(forKey: Keys.backup) != nil
    }

    /// The CleanSpace process that last applied the takeover. A watchdog only
    /// restores for its own process: after a quick quit-and-relaunch the new
    /// instance owns the takeover, and the old watchdog must leave it alone.
    var ownerPID: pid_t? {
        defaults.synchronize()
        let value = defaults.integer(forKey: Keys.owner)
        return value == 0 ? nil : pid_t(value)
    }

    /// True when CleanSpace's own Dock should be on screen.
    var showsCustomDock: Bool { isEnabled && hideDock }

    func enable() {
        isEnabled = true
        defaults.set(true, forKey: Keys.enabled)
        apply()
        onChange?()
    }

    func disable() {
        revertSystem()
        isEnabled = false
        defaults.set(false, forKey: Keys.enabled)
        onChange?()
    }

    func setOptions(hideDock: Bool, hideFinderIcons: Bool) {
        if isEnabled { revertSystem() }
        self.hideDock = hideDock
        self.hideFinderIcons = hideFinderIcons
        defaults.set(hideDock, forKey: Keys.hideDock)
        defaults.set(hideFinderIcons, forKey: Keys.hideFinder)
        if isEnabled { apply() }
        onChange?()
    }

    /// Pushes the takeover settings to macOS. Safe to call repeatedly.
    func apply() {
        backupIfNeeded()
        defaults.set(Int(ProcessInfo.processInfo.processIdentifier), forKey: Keys.owner)
        Log.takeover.notice("apply: hideDock=\(self.hideDock) hideFinderIcons=\(self.hideFinderIcons)")
        TakeoverWatchdog.start()
        if hideDock {
            SystemPrefs.write(Domain.dock, "autohide", bool: true)
            SystemPrefs.write(Domain.dock, "autohide-delay", float: 1000)
            SystemPrefs.write(Domain.dock, "autohide-time-modifier", float: 0)
            // macOS still slides its Dock in over full-screen apps (autohide-delay
            // doesn't apply there, and there's no switch to turn it off). Moving it
            // to the side, small and unmagnified, keeps the bottom edge for
            // CleanSpace's Dock.
            SystemPrefs.write(Domain.dock, "orientation", string: "left")
            SystemPrefs.write(Domain.dock, "tilesize", float: 16)
            SystemPrefs.write(Domain.dock, "magnification", bool: false)
            SystemPrefs.restart("Dock")
        }
        if hideFinderIcons {
            SystemPrefs.write(Domain.finder, "CreateDesktop", bool: false)
            SystemPrefs.restart("Finder")
        }
        // Apple's own desktop widgets and "click wallpaper to reveal desktop" fight
        // with CleanSpace's home screen, so both go away while it's in charge.
        SystemPrefs.write(Domain.windowManager, "StandardHideWidgets", bool: true)
        SystemPrefs.write(Domain.windowManager, "StageManagerHideWidgets", bool: true)
        SystemPrefs.write(Domain.windowManager, "EnableStandardClickToShowDesktop", bool: false)
        SystemPrefs.restart("WindowManager")
    }

    /// Per-style menu bar auto-hide. Only while takeover is on (so it's backed up).
    func setMenuBarHidden(_ hidden: Bool) {
        guard isEnabled else { return }
        backupIfNeeded()
        Log.takeover.info("menu bar hidden: \(hidden)")
        SystemPrefs.setMenuBarHidden(hidden)
    }

    /// The Mac's own wallpaper follows the style's photo, for the menu bar drawn over it.
    /// Only while takeover is on, and only once the original is safely backed up.
    func showWallpaper(_ path: String?) {
        guard isEnabled, let path, FileManager.default.fileExists(atPath: path) else { return }
        backupIfNeeded()
        guard let data = defaults.data(forKey: Keys.backup),
              var backup = try? JSONDecoder().decode(Backup.self, from: data) else { return }
        if backup.wallpaperStore == nil {
            guard let original = MacWallpaper.snapshot() else { return }
            backup.wallpaperStore = original
            guard let data = try? JSONEncoder().encode(backup) else { return }
            defaults.set(data, forKey: Keys.backup)
            defaults.synchronize()
        }
        MacWallpaper.show(path)
    }

    /// Puts the user's original macOS settings back. Doesn't change `isEnabled`,
    /// so the takeover comes back on the next launch.
    func revertSystem() {
        guard let data = defaults.data(forKey: Keys.backup),
              let backup = try? JSONDecoder().decode(Backup.self, from: data) else { return }
        Log.takeover.notice("revert: restoring original macOS settings")
        defaults.removeObject(forKey: Keys.owner)
        SystemPrefs.restore(Domain.dock, "autohide", bool: backup.dockAutohide)
        SystemPrefs.restore(Domain.dock, "autohide-delay", float: backup.dockDelay)
        SystemPrefs.restore(Domain.dock, "autohide-time-modifier", float: backup.dockModifier)
        if backup.hasPlacement == true {
            SystemPrefs.restore(Domain.dock, "orientation", string: backup.dockOrientation)
            SystemPrefs.restore(Domain.dock, "tilesize", float: backup.dockTilesize)
            SystemPrefs.restore(Domain.dock, "magnification", bool: backup.dockMagnification)
        }
        SystemPrefs.restore(Domain.finder, "CreateDesktop", bool: backup.finderCreateDesktop)
        SystemPrefs.restore(Domain.windowManager, "StandardHideWidgets", bool: backup.hideWidgets)
        SystemPrefs.restore(Domain.windowManager, "StageManagerHideWidgets", bool: backup.stageHideWidgets)
        SystemPrefs.restore(Domain.windowManager, "EnableStandardClickToShowDesktop", bool: backup.clickToShowDesktop)
        SystemPrefs.setMenuBarHidden(backup.menuBarHidden)
        if MacWallpaper.putBack(backup.wallpaperStore) { SystemPrefs.restart("WallpaperAgent", force: true) }
        SystemPrefs.restart("Dock")
        SystemPrefs.restart("Finder")
        SystemPrefs.restart("WindowManager")
        defaults.removeObject(forKey: Keys.backup)
    }

    private func backupIfNeeded() {
        if let data = defaults.data(forKey: Keys.backup) {
            // Backups from before the Dock was moved aside lack its placement; add it
            // now, while macOS still has the user's own values.
            guard var backup = try? JSONDecoder().decode(Backup.self, from: data), backup.hasPlacement != true else { return }
            backup.recordPlacement()
            if let data = try? JSONEncoder().encode(backup) { defaults.set(data, forKey: Keys.backup) }
            return
        }
        var backup = Backup(
            dockAutohide: SystemPrefs.read(Domain.dock, "autohide").flatMap { ($0 as? NSNumber)?.boolValue },
            dockDelay: SystemPrefs.read(Domain.dock, "autohide-delay").flatMap { ($0 as? NSNumber)?.doubleValue },
            dockModifier: SystemPrefs.read(Domain.dock, "autohide-time-modifier").flatMap { ($0 as? NSNumber)?.doubleValue },
            finderCreateDesktop: SystemPrefs.read(Domain.finder, "CreateDesktop").flatMap { ($0 as? NSNumber)?.boolValue },
            hideWidgets: readBool(Domain.windowManager, "StandardHideWidgets"),
            stageHideWidgets: readBool(Domain.windowManager, "StageManagerHideWidgets"),
            clickToShowDesktop: readBool(Domain.windowManager, "EnableStandardClickToShowDesktop"),
            menuBarHidden: SystemPrefs.menuBarHiddenValue())
        backup.recordPlacement()
        if let data = try? JSONEncoder().encode(backup) { defaults.set(data, forKey: Keys.backup) }
    }

    private func readBool(_ domain: String, _ key: String) -> Bool? {
        SystemPrefs.read(domain, key).flatMap { ($0 as? NSNumber)?.boolValue }
    }

    struct Backup: Codable {
        var dockAutohide: Bool?
        var dockDelay: Double?
        var dockModifier: Double?
        var finderCreateDesktop: Bool?
        var hideWidgets: Bool?
        var stageHideWidgets: Bool?
        var clickToShowDesktop: Bool?
        var menuBarHidden: Bool?
        /// macOS's wallpaper settings file, saved before the first change.
        var wallpaperStore: Data? = nil
        var hasPlacement: Bool?
        var dockOrientation: String?
        var dockTilesize: Double?
        var dockMagnification: Bool?

        mutating func recordPlacement() {
            hasPlacement = true
            dockOrientation = SystemPrefs.read(Domain.dock, "orientation") as? String
            dockTilesize = (SystemPrefs.read(Domain.dock, "tilesize") as? NSNumber)?.doubleValue
            dockMagnification = (SystemPrefs.read(Domain.dock, "magnification") as? NSNumber)?.boolValue
        }
    }

    private enum Domain {
        static let dock = "com.apple.dock"
        static let finder = "com.apple.finder"
        static let windowManager = "com.apple.WindowManager"
    }

    private enum Keys {
        static let enabled = "takeover.enabled"
        static let hideDock = "takeover.hideDock"
        static let hideFinder = "takeover.hideFinderIcons"
        static let backup = "takeover.backup"
        static let owner = "takeover.ownerPID"
    }
}

/// Thin wrapper over `defaults` / `killall` for other apps' preference domains.
enum SystemPrefs {
    static func read(_ domain: String, _ key: String) -> Any? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }

    static func write(_ domain: String, _ key: String, bool: Bool) {
        run("/usr/bin/defaults", ["write", domain, key, "-bool", bool ? "true" : "false"])
    }

    static func write(_ domain: String, _ key: String, float: Double) {
        run("/usr/bin/defaults", ["write", domain, key, "-float", String(float)])
    }

    static func write(_ domain: String, _ key: String, string: String) {
        run("/usr/bin/defaults", ["write", domain, key, "-string", string])
    }

    static func restore(_ domain: String, _ key: String, string: String?) {
        if let string { write(domain, key, string: string) } else { delete(domain, key) }
    }

    static func restore(_ domain: String, _ key: String, bool: Bool?) {
        if let bool { write(domain, key, bool: bool) } else { delete(domain, key) }
    }

    static func restore(_ domain: String, _ key: String, float: Double?) {
        if let float { write(domain, key, float: float) } else { delete(domain, key) }
    }

    static func delete(_ domain: String, _ key: String) {
        run("/usr/bin/defaults", ["delete", domain, key])
    }

    /// Menu bar auto-hide lives in the global domain; apps pick it up from a
    /// distributed notification, so it changes instantly with no restart.
    static func menuBarHiddenValue() -> Bool? {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue
    }

    static func setMenuBarHidden(_ hidden: Bool?) {
        guard menuBarHiddenValue() != hidden else { return }
        CFPreferencesSetAppValue("_HIHideMenuBar" as CFString, hidden.map { NSNumber(value: $0) }, kCFPreferencesAnyApplication)
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("AppleInterfaceMenuBarHidingChangedNotification"), object: nil, userInfo: nil,
            deliverImmediately: true)
    }

    /// `force`: without letting it save its state over the file just written.
    static func restart(_ process: String, force: Bool = false) {
        run("/usr/bin/killall", (force ? ["-9"] : []) + [process])
    }

    private static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
