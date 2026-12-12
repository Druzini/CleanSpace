import Foundation

/// A whole desktop as data: what to show and what matters most, never where.
/// The layout engine and the photo decide places and colors. Rules write it now;
/// Claude will return the same JSON.
struct DeskRecipe: Codable, Equatable {
    struct Widget: Codable, Equatable {
        enum Weight: String, Codable { case main, normal, optional }
        var kind: WidgetKind
        var weight: Weight
        var config: [String: String] = [:]
    }

    var name: String
    var symbol: String
    /// A photo in the wallpaper library; nil keeps a built-in scene.
    var photoID: String?
    var isDark: Bool
    var headline: Headline
    var widgets: [Widget]
    /// Apps in the Dock, in order.
    var dock: [String]

    var plan: [PlannedWidget] {
        widgets.map { w in
            let all = w.kind.sizes
            let sizes: [WidgetSize] = switch w.weight {
            // A player with nothing playing is an empty box: never the biggest size.
            case .main: all.sorted { $0.w * $0.h > $1.w * $1.h }
                .filter { ($0 != .wide || w.kind == .games) && ($0 != .large || w.kind != .nowPlaying) }
            case .normal where w.kind == .clock || w.kind == .weather: [.small, .medium]
            case .normal: all.filter { $0.w * $0.h <= WidgetSize.medium.w * WidgetSize.medium.h || $0 == .tall }
            case .optional: all.contains(.small) ? [.small] : [all[0], .medium]
            }
            let importance: WidgetImportance = switch w.weight {
            case .main: .hero
            case .normal: .secondary
            case .optional: .optional
            }
            return PlannedWidget(kind: w.kind, importance: importance, sizes: sizes.isEmpty ? all : sizes, config: w.config)
        }
    }

    func style(id: String, photoPath: String?) -> Style {
        Style(id: id, name: name, symbol: symbol, tagline: "Built around how you use your Mac.",
              wallpaper: isDark ? .cinema : .duskLake, customWallpaperPath: photoPath, dim: 0,
              look: isDark ? .dark : .frost, accentHex: "#F5F5F7", font: .standard, headline: headline,
              dockShape: .edge, hideMenuBar: true)
    }
}

/// What the rules know about a wallpaper.
struct PhotoChoice: Equatable {
    var id: String
    var luminance: Double
    /// Mean of the photo's interest map: 0 quiet … 1 busy.
    var busyness: Double
    /// 0 grey … 1 vivid.
    var colorfulness = 0.2
    var pixelWidth: Int
    /// Another style already shows it.
    var isUsed = false
}

enum RecipeMaker {
    struct Context {
        var apps: [AppUse] = []
        var hasGoogle = false
        var photos: [PhotoChoice] = []
        /// The Dock to fall back on when nothing is known about usage.
        var currentDock: [String] = []
        var browser: String?
        var now = Date()
    }

    static let maxWidgets = 6, maxDock = 9

    /// `attempt` counts "show me another": 0 is balanced, 1 is calm with fewer widgets,
    /// 2 leads with the second interest; each takes the next best photo.
    static func make(_ profile: UserProfile, _ context: Context, attempt: Int = 0) -> DeskRecipe {
        var interests = profile.active
        let kind = attempt % 3
        if kind == 2, interests.count > 1 { interests.append(interests.removeFirst()) }
        let photo = photo(for: interests, from: context.photos, attempt: attempt)
        return DeskRecipe(name: "My Desktop", symbol: "sparkles", photoID: photo?.id,
                          isDark: (photo?.luminance ?? (prefersDark(interests) ? 0 : 1)) < 0.3,
                          headline: kind == 0 ? .greeting : .weekday,
                          widgets: widgets(for: interests, hasGoogle: context.hasGoogle, limit: kind == 1 ? 4 : maxWidgets),
                          dock: dock(profile, context))
    }

    private static func tools(_ interest: Interest, hasGoogle: Bool) -> [WidgetKind] {
        switch interest {
        case .web: hasGoogle ? [.mail] : []      // the calendar leads instead
        case .coding: [.todo, .system]
        case .studying: [.pomodoro, .todo]
        case .writing: hasGoogle ? [.drive, .notes] : [.notes]
        case .creative: [.recents]
        case .music, .watching: [.nowPlaying]
        case .games: [.games]
        case .chat: []
        }
    }

    static func widgets(for interests: [Interest], hasGoogle: Bool, limit: Int) -> [DeskRecipe.Widget] {
        // One tool per interest first, so a third interest isn't pushed out by the first one's extras.
        let lists = interests.map { tools($0, hasGoogle: hasGoogle) }
        var wanted = lists.compactMap(\.first)
        let essentials: [WidgetKind] = [.calendar, .clock, .weather]
        let room = limit - essentials.count
        var kinds: [WidgetKind] = []
        wanted += lists.flatMap { $0.dropFirst() }
        for k in wanted where !kinds.contains(k) && kinds.count < room { kinds.append(k) }
        // The main interest has no widget of its own: the day ahead takes the lead.
        let leads = lists.first?.isEmpty == false
        let ordered: [WidgetKind] = leads ? kinds + essentials : [essentials[0]] + kinds + Array(essentials.dropFirst())
        return ordered.enumerated().map { i, k in
            let config: [String: String] = switch k {
            case .clock: ["greeting": "0"]     // the headline already greets
            case .todo: ["title": "Today"]
            default: [:]
            }
            return DeskRecipe.Widget(kind: k, weight: i == 0 ? .main : .normal, config: config)
        }
    }

    private static func prefersDark(_ interests: [Interest]) -> Bool {
        guard let first = interests.first else { return false }
        return [.games, .watching, .coding].contains(first)
    }

    static func photo(for interests: [Interest], from photos: [PhotoChoice], attempt: Int) -> PhotoChoice? {
        guard !photos.isEmpty else { return nil }
        let target = prefersDark(interests) ? 0.2 : 0.5
        func score(_ p: PhotoChoice) -> Double {
            // Calm wins: a vivid or busy picture is fun for a day, not behind every window.
            -abs(p.luminance - target) - p.busyness * 1.2 - max(0, p.colorfulness - 0.35) - (p.isUsed ? 0.6 : 0) - (p.pixelWidth < 3000 ? 0.5 : 0)
        }
        let ranked = photos.sorted { score($0) != score($1) ? score($0) > score($1) : $0.id < $1.id }
        return ranked[attempt % ranked.count]
    }

    /// The apps really in use: browser first, helpers and switched-off interests left out.
    static func dock(_ profile: UserProfile, _ context: Context) -> [String] {
        let off = Set(profile.lines.filter { !$0.isOn }.map(\.interest))
        let hidden: Set<String> = ["com.apple.systempreferences", "com.apple.AppStore", "com.apple.tips", "app.cleanspace.CleanSpace",
                                   "com.apple.finder", "com.apple.Preview"]
        let used = context.apps
            .filter { use in
                !UserProfile.opensByItself(use) && !hidden.contains(use.bundleID ?? "")
                    && use.days.count >= 2 && !(Interest.of(use).map(off.contains) ?? false)
            }
            .map { ($0.path, UserProfile.score($0, now: context.now)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
        var result = used.isEmpty ? context.currentDock : used
        if let browser = context.browser { result = [browser] + result.filter { $0 != browser } }
        return Array(result.prefix(maxDock))
    }
}
