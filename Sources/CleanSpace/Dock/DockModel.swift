import AppKit

struct DockItem: Identifiable, Hashable {
    let path: String
    let isPinned: Bool
    let isRunning: Bool
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { DockOrdering.displayName(path) }
}

/// Pure helpers for Dock ordering (unit-tested).
enum DockOrdering {
    static let finderPath = "/System/Library/CoreServices/Finder.app"

    /// Inserts `paths` before `target` (or at the end). Paths already in the list move.
    static func insert(_ paths: [String], before target: String?, into list: [String]) -> [String] {
        let incoming = paths.map(normalize)
        var result = list.filter { !incoming.contains($0) }
        let index = target.flatMap { result.firstIndex(of: normalize($0)) } ?? result.count
        result.insert(contentsOf: incoming, at: index)
        return result
    }

    /// Reads app paths from the macOS Dock's `persistent-apps` tiles.
    static func parseSystemDock(_ tiles: [[String: Any]]) -> [String] {
        tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let string = file["_CFURLString"] as? String else { return nil }
            let url = URL(string: string) ?? URL(fileURLWithPath: string)
            return normalize(url.path)
        }
    }

    static func systemDockApps() -> [String] {
        let tiles = SystemPrefs.read("com.apple.dock", "persistent-apps") as? [[String: Any]] ?? []
        return parseSystemDock(tiles).filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func normalize(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func displayName(_ path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// Pinned + running apps for CleanSpace's Dock.
@MainActor
final class DockModel: ObservableObject {
    /// The active style's pinned apps.
    @Published private(set) var pinned: [String] {
        didSet {
            pinnedByStyle[activeStyleID] = pinned
            save()
        }
    }
    @Published private(set) var running: [String] = []
    @Published var iconSize: Double { didSet { defaults.set(iconSize, forKey: Keys.size) } }
    @Published var magnify: Bool { didSet { defaults.set(magnify, forKey: Keys.magnify) } }
    /// Show the front app's menus in the free strip right of the Dock.
    @Published var showsAppMenu: Bool { didSet { defaults.set(showsAppMenu, forKey: Keys.appMenu) } }

    private let defaults = AppEnvironment.defaults
    private var observers: [NSObjectProtocol] = []
    private var pinnedByStyle: [String: [String]] = [:]
    private var activeStyleID = StylePresets.defaultID
    /// The user's own Dock apps; every style starts from this list.
    private var basePinned: [String]
    /// Which apps the user uses in each style (feeds the command bar).
    let usage = AppUsage()

    init() {
        defaults.register(defaults: [Keys.size: 58.0, Keys.magnify: true, Keys.appMenu: true])
        iconSize = defaults.double(forKey: Keys.size)
        magnify = defaults.bool(forKey: Keys.magnify)
        showsAppMenu = defaults.bool(forKey: Keys.appMenu)
        basePinned = defaults.stringArray(forKey: Keys.pinned) ?? DockOrdering.systemDockApps()
        if let data = defaults.data(forKey: Keys.byStyle),
           let saved = try? JSONDecoder().decode([String: [String]].self, from: data) {
            pinnedByStyle = saved
        }
        pinned = basePinned
        migrateIfNeeded()

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let path = app?.bundleURL.map { DockOrdering.normalize($0.path) }
            MainActor.assumeIsolated {
                guard let self, let path, app?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
                self.usage.record(path, style: self.activeStyleID)
            }
        })
        refreshRunning()
    }

    /// Finder is always first, like the macOS Dock.
    var pinnedItems: [DockItem] {
        ([DockOrdering.finderPath] + pinned.filter { $0 != DockOrdering.finderPath }).map {
            DockItem(path: $0, isPinned: true, isRunning: running.contains($0))
        }
    }

    var runningItems: [DockItem] {
        running.filter { !pinned.contains($0) && $0 != DockOrdering.finderPath }.map {
            DockItem(path: $0, isPinned: false, isRunning: true)
        }
    }

    func refreshRunning() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { $0.bundleURL.map { DockOrdering.normalize($0.path) } }
    }

    // MARK: Actions

    /// Launches or activates (and reopens a window, like the real Dock).
    func open(_ path: String) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
    }

    func open(files: [URL], with appPath: String) {
        NSWorkspace.shared.open(files, withApplicationAt: URL(fileURLWithPath: appPath),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    func runningApp(_ path: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL.map { DockOrdering.normalize($0.path) } == path }
    }

    func quit(_ path: String) { runningApp(path)?.terminate() }
    func hide(_ path: String) { runningApp(path)?.hide() }

    func pin(_ path: String) { pinned = DockOrdering.insert([path], before: nil, into: pinned) }
    func unpin(_ path: String) { pinned.removeAll { $0 == path } }
    func isPinned(_ path: String) -> Bool { path == DockOrdering.finderPath || pinned.contains(path) }

    /// Handles a drop on the Dock: apps get pinned/reordered, documents open in the target app.
    func drop(_ urls: [URL], on target: String?) {
        let apps = urls.filter { $0.pathExtension == "app" }.map(\.path)
        if apps.count == urls.count {
            pinned = DockOrdering.insert(apps, before: target, into: pinned)
        } else if let target {
            open(files: urls, with: target)
        }
    }

    func importFromSystemDock() {
        let apps = DockOrdering.systemDockApps()
        guard !apps.isEmpty else { return }
        basePinned = apps
        defaults.set(apps, forKey: Keys.pinned)
        pinned = apps
    }

    /// Switches to a style's Dock apps (created from the base list + style extras on first use).
    func activate(styleID: String) {
        activeStyleID = styleID
        pinned = pinnedByStyle[styleID] ?? Self.initialApps(for: styleID, base: basePinned)
    }

    /// The apps a style shows, also while another one is in use.
    func apps(for styleID: String) -> [String] {
        styleID == activeStyleID ? pinned : pinnedByStyle[styleID] ?? Self.initialApps(for: styleID, base: basePinned)
    }

    /// A new style's Dock.
    func install(_ apps: [String], for styleID: String) {
        pinnedByStyle[styleID] = apps
        save()
    }

    static func initialApps(for styleID: String, base: [String]) -> [String] {
        DockDefaults.apps(for: styleID, base: base, browser: DockDefaults.defaultBrowser(),
                          extras: DockDefaults.installedExtras(for: styleID), info: DockDefaults.info)
    }

    /// Version 1 gave every style a copy of the whole Dock. Styles whose list
    /// was never edited get the new, style-specific defaults.
    private func migrateIfNeeded() {
        guard defaults.integer(forKey: Keys.version) < 2 else { return }
        for (style, apps) in pinnedByStyle
        where apps == DockDefaults.legacyApps(for: style, base: basePinned, extras: DockDefaults.installedExtras(for: style)) {
            pinnedByStyle[style] = nil
        }
        defaults.set(2, forKey: Keys.version)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(pinnedByStyle) { defaults.set(data, forKey: Keys.byStyle) }
    }

    private enum Keys {
        static let pinned = "dock.pinned"
        static let byStyle = "dock.pinnedByStyle"
        static let size = "dock.iconSize"
        static let magnify = "dock.magnify"
        static let appMenu = "dock.appMenu"
        static let version = "dock.pinnedVersion"
    }
}
