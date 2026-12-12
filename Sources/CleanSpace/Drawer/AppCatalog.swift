import SwiftUI

struct AppEntry: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let category: String
    var bundleID: String? = nil
    /// From Spotlight; nil when never opened (or not indexed).
    var lastUsed: Date? = nil
    var id: String { path }
}

/// Every installed app, grouped by its App Store category.
@MainActor
final class AppCatalog: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []

    func reload() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppCatalog.scan() }.value
            load(found)
        }
    }

    func load(_ found: [AppEntry]) { apps = found }

    nonisolated static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", "\(home)/Applications"]
        var seen = Set<String>()
        var result: [AppEntry] = []

        func add(_ path: String, utilityHint: Bool) {
            guard let bundle = Bundle(path: path) else { return }
            let key = bundle.bundleIdentifier ?? path
            guard seen.insert(key).inserted else { return }
            let info = bundle.infoDictionary ?? [:]
            // Web apps installed from Chrome ("Install app") live in ~/Applications/Chrome Apps.
            let isChromeApp = bundle.bundleIdentifier?.hasPrefix("com.google.Chrome.app.") == true
                || path.contains("/Chrome Apps")
            let category = isChromeApp ? "Chrome Apps"
                : (info["LSApplicationCategoryType"] as? String).map(categoryName) ?? (utilityHint ? "Utilities" : "Other")
            result.append(AppEntry(path: path, name: DockOrdering.displayName(path), category: category,
                                   bundleID: bundle.bundleIdentifier, lastUsed: lastUsed(path)))
        }

        for root in roots {
            let items = (try? fm.contentsOfDirectory(atPath: root)) ?? []
            for item in items where !item.hasPrefix(".") {
                let path = "\(root)/\(item)"
                if item.hasSuffix(".app") {
                    add(path, utilityHint: root.hasSuffix("Utilities"))
                } else if root == "/Applications" || root == "\(home)/Applications", item != "Utilities" {
                    // One level of folders, e.g. /Applications/Microsoft Office/… or ~/Applications/Chrome Apps/…
                    for sub in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where sub.hasSuffix(".app") {
                        add("\(path)/\(sub)", utilityHint: false)
                    }
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func lastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// "public.app-category.developer-tools" → "Developer Tools"
    nonisolated static func categoryName(_ type: String) -> String {
        let raw = type.replacingOccurrences(of: "public.app-category.", with: "")
        if raw.hasSuffix("-games") || raw == "games" { return "Games" }
        return raw.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }
}

/// A few folders instead of one long list: the App Store's many small categories, grouped.
struct AppFolder: Identifiable, Equatable {
    let name: String
    /// By name.
    let apps: [AppEntry]
    var id: String { name }

    /// What the closed folder shows: the apps in use first.
    var front: [AppEntry] {
        apps.sorted { a, b in
            let x = a.lastUsed ?? .distantPast, y = b.lastUsed ?? .distantPast
            return x != y ? x > y : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

enum AppFolders {
    static let columns = 5, rows = 2

    private static let groups: [(name: String, categories: Set<String>)] = [
        ("Productivity", ["Productivity", "Business", "Finance"]),
        ("Media", ["Video", "Music", "Entertainment", "Photography", "Graphics Design"]),
        ("Social", ["Social Networking"]),
        ("Learning", ["Education", "Books", "Reference", "News"]),
        ("Developer", ["Developer Tools"]),
        ("Games", ["Games"]),
        ("Chrome Apps", ["Chrome Apps"]),
        ("Life", ["Travel", "Healthcare Fitness", "Medical", "Lifestyle", "Sports", "Weather", "Food Drink", "Navigation"]),
        ("Utilities", ["Utilities", "Utility"]),
    ]

    static func make(_ apps: [AppEntry]) -> [AppFolder] {
        let byGroup = Dictionary(grouping: apps) { app in
            groups.first { $0.categories.contains(app.category) }?.name ?? "Other"
        }
        return (groups.map(\.name) + ["Other"]).compactMap { name in
            byGroup[name].map { found in
                AppFolder(name: name, apps: found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
            }
        }
    }

    /// The last apps used that aren't already one click away in the Dock.
    static func recent(_ apps: [AppEntry], inDock: Set<String>, count: Int) -> [AppEntry] {
        Array(apps.filter { $0.lastUsed != nil && !inDock.contains($0.path) && $0.bundleID != "app.cleanspace.CleanSpace" }
            .sorted { $0.lastUsed! > $1.lastUsed! }.prefix(count))
    }

    static func search(_ apps: [AppEntry], _ query: String) -> [AppEntry] {
        func starts(_ a: AppEntry) -> Bool { a.name.lowercased().hasPrefix(query.lowercased()) }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { a, b in starts(a) != starts(b) ? starts(a) : a.name < b.name }
    }

    static func pages<T>(_ items: [T], size: Int) -> [[T]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }
}
