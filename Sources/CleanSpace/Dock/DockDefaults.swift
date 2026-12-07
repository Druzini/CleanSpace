import AppKit

/// Which apps each style's Dock starts with, built from the user's own Dock
/// apps so every style feels personal but different:
///
/// - Work: everything from the user's Dock.
/// - Minimal: the browser plus four everyday apps, no games, chat or media.
/// - Focus: work and study apps only (no chat, games, music or video) + Notes/Reminders/Calendar.
/// - Media: the browser plus music, video and photo apps.
/// - Gaming: the browser, game launchers, games and Discord.
///
/// Pure (all lookups are injected), so it's unit-tested.
enum DockDefaults {
    struct AppInfo {
        var category: String?      // LSApplicationCategoryType, e.g. "public.app-category.games"
        var bundleID: String?
        var name: String = ""
    }

    /// Web apps (e.g. installed from Chrome) carry no category, so known names count too.
    static let mediaNames: Set<String> = ["spotify", "youtube", "youtube music", "netflix", "disney+", "prime video",
                                          "apple tv", "tv", "music", "podcasts", "twitch", "vlc", "iina", "plex"]
    static let chatNames: Set<String> = ["whatsapp", "whatsapp web", "telegram", "messenger", "instagram",
                                         "facebook", "x", "twitter", "discord", "messages"]

    static let minimalCount = 5

    static func apps(for styleID: String, base: [String], browser: String?, extras: [String],
                     info: (String) -> AppInfo) -> [String] {
        func cat(_ p: String) -> String { info(p).category?.replacingOccurrences(of: "public.app-category.", with: "") ?? "" }
        func id(_ p: String) -> String { info(p).bundleID ?? "" }
        func name(_ p: String) -> String { info(p).name.lowercased() }
        func isDistraction(_ p: String) -> Bool {
            StylePresets.distractions.contains(id(p)) || cat(p) == "social-networking" || chatNames.contains(name(p))
        }
        func isGame(_ p: String) -> Bool { cat(p) == "games" || cat(p).hasSuffix("-games") }
        func isMedia(_ p: String) -> Bool {
            ["music", "entertainment", "video", "photography"].contains(cat(p)) || mediaNames.contains(name(p))
        }

        let withBrowser: ([String]) -> [String] = { list in
            guard let browser else { return list }
            return [browser] + list.filter { $0 != browser }
        }
        var result: [String]
        switch styleID {
        case "work":
            result = base
        case "minimal":
            result = withBrowser(base.filter { !isDistraction($0) && !isGame($0) && !isMedia($0) })
            result = Array(result.prefix(minimalCount))
        case "focus":
            result = base.filter { !isDistraction($0) && !isGame($0) && !isMedia($0) }
        case "media":
            result = withBrowser(base.filter(isMedia))
        case "gaming":
            result = withBrowser(base.filter { isGame($0) || id($0) == "com.hnc.Discord" || name($0) == "discord" })
        default:
            result = base
        }
        result = DockOrdering.insert(extras.filter { !result.contains($0) }, before: nil, into: result)
        // Never pin the Finder twice (it's always first) and drop duplicates.
        var seen = Set<String>()
        return result.filter { $0 != DockOrdering.finderPath && seen.insert($0).inserted }
    }

    /// What version 1 created for a style; lists still equal to this were never edited.
    static func legacyApps(for styleID: String, base: [String], extras: [String]) -> [String] {
        DockOrdering.insert(extras, before: nil, into: base)
    }

    // MARK: Live lookups

    static func info(_ path: String) -> AppInfo {
        let dict = Bundle(path: path)?.infoDictionary
        return AppInfo(category: dict?["LSApplicationCategoryType"] as? String,
                       bundleID: dict?["CFBundleIdentifier"] as? String,
                       name: DockOrdering.displayName(path))
    }

    /// The user's default web browser (Chrome, Safari, Arc…).
    static func defaultBrowser() -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            .map { DockOrdering.normalize($0.path) }
    }

    static func installedExtras(for styleID: String) -> [String] {
        StylePresets.dockExtras(for: styleID).compactMap {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0).map { DockOrdering.normalize($0.path) }
        }
    }
}

/// Counts which apps the user brings to the front in each style, so the
/// command bar can suggest "your apps for this style" first.
@MainActor
final class AppUsage {
    private(set) var counts: [String: [String: Int]] = [:]   // style → app path → activations
    private let defaults = AppEnvironment.defaults
    private var saveTask: Task<Void, Never>?
    private static let key = "usage.appsByStyle"

    init() {
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: [String: Int]].self, from: data) {
            counts = saved
        }
    }

    func record(_ path: String, style: String) {
        counts[style, default: [:]][path, default: 0] += 1
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            if let data = try? JSONEncoder().encode(self.counts) { self.defaults.set(data, forKey: Self.key) }
        }
    }

    func count(_ path: String, style: String) -> Int { counts[style]?[path] ?? 0 }

    /// Most used apps in a style, most used first.
    func top(style: String, limit: Int) -> [String] {
        (counts[style] ?? [:]).sorted { $0.value > $1.value }.prefix(limit).map(\.key)
    }
}
