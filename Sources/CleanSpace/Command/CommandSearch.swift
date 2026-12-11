import Foundation

/// What a command-bar row does when chosen.
enum CommandAction: Hashable {
    case openApp(String)
    case applyStyle(String)
    case openURL(URL)
    case openWorkspace(UUID)
    case builtin(BuiltinCommand)
}

enum BuiltinCommand: String, CaseIterable, Hashable {
    case editHome, addWidget, allApps, styles, cleanDesktop, settings

    var title: String {
        switch self {
        case .editHome: "Edit Home Screen"
        case .addWidget: "Add Widget"
        case .allApps: "All Apps"
        case .styles: "Show Styles"
        case .cleanDesktop: "Clean Up Desktop"
        case .settings: "CleanSpace Settings"
        }
    }

    var symbol: String {
        switch self {
        case .editHome: "square.grid.2x2"
        case .addWidget: "plus.square"
        case .allApps: "square.grid.3x3"
        case .styles: "paintpalette"
        case .cleanDesktop: "wand.and.stars"
        case .settings: "gearshape"
        }
    }

    /// Extra words that find this command.
    var keywords: [String] {
        switch self {
        case .editHome: ["widgets", "layout", "customize"]
        case .addWidget: ["widget", "new"]
        case .allApps: ["drawer", "launchpad", "applications"]
        case .styles: ["mode", "theme", "switch"]
        case .cleanDesktop: ["tidy", "organize", "files"]
        case .settings: ["preferences", "options"]
        }
    }
}

enum CommandIcon: Hashable {
    case app(String)                       // path, for the real app icon
    case symbol(String, accentHex: String?)
}

struct CommandItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let icon: CommandIcon
    let action: CommandAction
}

struct CommandSection: Identifiable, Hashable {
    let title: String
    let items: [CommandItem]
    var id: String { title }
}

/// Everything the command bar can search, gathered by the app.
struct CommandSources {
    var apps: [AppEntry] = []
    var styles: [Style] = []
    var activeStyleID = StylePresets.defaultID
    var workspaces: [(id: UUID, name: String, symbol: String)] = []
    /// How often each app path was used in the active style.
    var usage: (String) -> Int = { _ in 0 }
    /// Apps to suggest before anything is typed (most used in this style, or its Dock).
    var suggested: [String] = []
    /// Files Spotlight found for the current query (arrives a moment after typing).
    var files: [String] = []
}

/// Ranking and result building. Pure, so it's unit-tested.
enum CommandSearch {
    static let maxResults = 8

    /// How well `query` matches `text`; nil when it doesn't. Higher is better.
    /// exact > prefix > initials ("vsc" → Visual Studio Code) > word prefix > substring > in-order letters.
    static func score(_ query: String, _ text: String) -> Int? {
        let q = fold(query), t = fold(text)
        guard !q.isEmpty, !t.isEmpty else { return nil }
        if t == q { return 1000 }
        if t.hasPrefix(q) { return 900 - min(t.count - q.count, 50) }
        let words = t.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." || $0 == "_" })
        let initials = String(words.compactMap(\.first))
        if q.count >= 2, initials.hasPrefix(q) { return 800 }
        if words.contains(where: { $0.hasPrefix(q) }) { return 700 }
        if t.contains(q) { return 500 }
        // Letters in order, fewer gaps is better.
        var gaps = 0, ti = t.startIndex
        for ch in q {
            guard let found = t[ti...].firstIndex(of: ch) else { return nil }
            gaps += t.distance(from: ti, to: found)
            ti = t.index(after: found)
        }
        return max(100, 300 - gaps * 10)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    static func results(for rawQuery: String, in src: CommandSources) -> [CommandSection] {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        let activeName = src.styles.first { $0.id == src.activeStyleID }?.name ?? "this Style"
        if query.isEmpty {
            let byPath = Dictionary(src.apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            let suggested = src.suggested.prefix(6).map { path in
                appItem(path: path, name: byPath[path]?.name ?? DockOrdering.displayName(path), subtitle: "App")
            }
            let styles = src.styles.filter { $0.id != src.activeStyleID }.map(styleItem)
            let actions = BuiltinCommand.allCases.map(builtinItem)
            return [CommandSection(title: "Suggested in \(activeName)", items: suggested),
                    CommandSection(title: "Styles", items: styles),
                    CommandSection(title: "Actions", items: actions)].filter { !$0.items.isEmpty }
        }

        var scored: [(CommandItem, Int)] = []
        for app in src.apps {
            guard let s = score(query, app.name) else { continue }
            let bonus = min(src.usage(app.path) * 10, 200)
            scored.append((appItem(path: app.path, name: app.name, subtitle: app.category), s + bonus))
        }
        for style in src.styles {
            let s = max(score(query, style.name) ?? 0, score(query, "style \(style.name)").map { $0 - 50 } ?? 0)
            if s > 0, style.id != src.activeStyleID { scored.append((styleItem(style), s + 50)) }
        }
        for command in BuiltinCommand.allCases {
            let s = ([command.title] + command.keywords).compactMap { score(query, $0) }.max()
            if let s { scored.append((builtinItem(command), s - 30)) }
        }
        for ws in src.workspaces {
            if let s = score(query, ws.name) {
                scored.append((CommandItem(id: "ws:\(ws.id)", title: ws.name, subtitle: "Workspace",
                                           icon: .symbol(ws.symbol, accentHex: nil), action: .openWorkspace(ws.id)), s))
            }
        }
        let sorted = scored.sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0.title < $1.0.title) }
        // With a strong match, letters-in-order guesses are just noise.
        let floor = (sorted.first?.1 ?? 0) >= 700 ? 400 : 0
        let top = sorted.filter { $0.1 >= floor }.prefix(maxResults).map(\.0)
        var sections = [CommandSection(title: "Results", items: Array(top))].filter { !$0.items.isEmpty }
        if !src.files.isEmpty {
            sections.append(CommandSection(title: "Files", items: src.files.map(fileItem)))
        }
        sections.append(CommandSection(title: "Web", items: webItems(query)))
        return sections
    }

    /// "Open example.com" for things that look like addresses, then a Google search.
    static func webItems(_ query: String) -> [CommandItem] {
        var items: [CommandItem] = []
        if looksLikeURL(query) {
            let url = URL(string: query.contains("://") ? query : "https://\(query)")
            if let url {
                items.append(CommandItem(id: "url:\(url.absoluteString)", title: "Open \(query)", subtitle: "Website",
                                         icon: .symbol("globe", accentHex: nil), action: .openURL(url)))
            }
        }
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        if let url = components.url {
            items.append(CommandItem(id: "search:\(query)", title: "Search Google for “\(query)”", subtitle: "Web",
                                     icon: .symbol("magnifyingglass", accentHex: nil), action: .openURL(url)))
        }
        return items
    }

    static func looksLikeURL(_ s: String) -> Bool {
        if s.contains(" ") { return false }
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return true }
        let parts = s.split(separator: ".")
        return parts.count >= 2 && (parts.last?.count ?? 0) >= 2 && parts.allSatisfy { !$0.isEmpty }
            && parts.last!.allSatisfy(\.isLetter)
    }

    private static func appItem(path: String, name: String, subtitle: String) -> CommandItem {
        CommandItem(id: "app:\(path)", title: name, subtitle: subtitle, icon: .app(path), action: .openApp(path))
    }

    private static func fileItem(_ path: String) -> CommandItem {
        let url = URL(fileURLWithPath: path)
        let folder = url.deletingLastPathComponent().path
            .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        return CommandItem(id: "file:\(path)", title: url.lastPathComponent, subtitle: folder,
                           icon: .app(path), action: .openURL(url))
    }

    private static func styleItem(_ style: Style) -> CommandItem {
        CommandItem(id: "style:\(style.id)", title: "Switch to \(style.name)", subtitle: style.tagline,
                    icon: .symbol(style.symbol, accentHex: style.accent.hexString), action: .applyStyle(style.id))
    }

    private static func builtinItem(_ command: BuiltinCommand) -> CommandItem {
        CommandItem(id: "cmd:\(command.rawValue)", title: command.title, subtitle: "CleanSpace",
                    icon: .symbol(command.symbol, accentHex: nil), action: .builtin(command))
    }
}
