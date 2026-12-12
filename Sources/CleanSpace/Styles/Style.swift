import Combine
import SwiftUI

// MARK: - Building blocks

enum WidgetLook: String, Codable, CaseIterable, Identifiable {
    case glass, frost, dark, light, neon
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum DockShape: String, Codable, CaseIterable, Identifiable {
    case edge, autoHide, floating, taskbar
    var id: String { rawValue }
    var title: String {
        switch self {
        case .edge: "Edge"
        case .autoHide: "Edge, auto-hide"
        case .floating: "Floating"
        case .taskbar: "Taskbar"
        }
    }

    /// Edge shapes sit flush on the bottom of the screen and grow out of it.
    var isEdge: Bool { self == .edge || self == .autoHide }
}

enum Headline: String, Codable, CaseIterable, Identifiable {
    case none, weekday, greeting
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None"
        case .weekday: "Big weekday"
        case .greeting: "Greeting & date"
        }
    }
}

enum StyleFont: String, Codable, CaseIterable, Identifiable {
    case standard, rounded, mono, serif
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var design: Font.Design {
        switch self {
        case .standard: .default
        case .rounded: .rounded
        case .mono: .monospaced
        case .serif: .serif
        }
    }
}

enum BuiltInWallpaper: String, Codable, CaseIterable, Identifiable {
    case duskLake, sage, cinema, neonGrid, skyPaper
    var id: String { rawValue }
    var title: String {
        switch self {
        case .duskLake: "Dusk Lake"
        case .sage: "Sage"
        case .cinema: "Cinema"
        case .neonGrid: "Neon Grid"
        case .skyPaper: "Sky Paper"
        }
    }
}

enum BlockMode: String, Codable, CaseIterable, Identifiable {
    case hide, quit
    var id: String { rawValue }
    var title: String { self == .hide ? "Hide them" : "Quit them" }
}

// MARK: - Style

/// A complete environment: look, wallpaper, Dock shape, menu bar and focus rules.
/// Widget layouts and Dock apps are stored per style in HomeStore / DockModel.
struct Style: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var symbol: String
    var tagline: String
    var wallpaper: BuiltInWallpaper
    var customWallpaperPath: String?
    var dim: Double
    var look: WidgetLook
    var accentHex: String
    /// The user picked the accent by hand. Otherwise the photo chooses it.
    var manualAccent: Bool? = nil
    var font: StyleFont
    var headline: Headline
    var dockShape: DockShape
    var hideMenuBar: Bool
    var blockedApps: [String] = []
    var blockMode: BlockMode = .hide
    var isBuiltIn = false

    /// Colors taken from the background (nil for built-in scenes).
    var derivedColors: DerivedColors? { ColorEngine.derive(self) }

    var accent: Color {
        if manualAccent != true, let derived = derivedColors { return derived.accent.color }
        return Color(hex: accentHex) ?? .accentColor
    }
    /// Text color that reads well on this style's widgets.
    var prefersLightContent: Bool { look != .light }
}

// MARK: - Presets

enum StylePresets {
    static let distractions = ["net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.apple.MobileSMS",
                               "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.facebook.archon"]

    static let all: [Style] = [
        Style(id: "minimal", name: "Minimal", symbol: "circle.dotted",
              tagline: "Calm and quiet. Just the essentials.",
              wallpaper: .duskLake, dim: 0, look: .frost, accentHex: "#F5F5F7", font: .standard,
              headline: .weekday, dockShape: .edge, hideMenuBar: true, isBuiltIn: true),
        Style(id: "focus", name: "Focus", symbol: "brain.head.profile",
              tagline: "Study mode: a timer, your tasks, no distractions.",
              wallpaper: .sage, dim: 0, look: .frost, accentHex: "#2E9E5B", font: .rounded,
              headline: .greeting, dockShape: .autoHide, hideMenuBar: true,
              blockedApps: distractions, blockMode: .hide, isBuiltIn: true),
        Style(id: "media", name: "Media", symbol: "play.tv",
              tagline: "Sit back. Watch and listen.",
              wallpaper: .cinema, dim: 0, look: .dark, accentHex: "#FF375F", font: .rounded,
              headline: .none, dockShape: .edge, hideMenuBar: true, isBuiltIn: true),
        Style(id: "gaming", name: "Gaming", symbol: "gamecontroller",
              tagline: "Your games, front and center.",
              wallpaper: .neonGrid, dim: 0, look: .neon, accentHex: "#00E5FF", font: .mono,
              headline: .none, dockShape: .edge, hideMenuBar: true, isBuiltIn: true),
        Style(id: "work", name: "Work", symbol: "briefcase",
              tagline: "Everything you need for the day.",
              wallpaper: .skyPaper, dim: 0, look: .glass, accentHex: "#0A84FF", font: .standard,
              headline: .none, dockShape: .edge, hideMenuBar: false, isBuiltIn: true),
    ]

    static let defaultID = "minimal"

    /// The library photo (by its Unsplash id) that suits each built-in style.
    static func photoID(for styleID: String) -> String? {
        switch styleID {
        case "minimal": "-g7axSVst6Y"   // violet peaks
        case "focus": "78A265wPiO4"     // misty green hills
        case "media": "h8nxGssjQXs"     // a car under the stars
        case "gaming": "3l3RwQdHRHg"    // northern lights in an ice canyon
        case "work": "T3vQ2Zdq4Fs"      // a quiet green coast
        default: nil
        }
    }

    /// Every style gets a photo: one whose photo is missing (or was never chosen) takes its
    /// default from the library, or any library photo. An empty library changes nothing.
    static func withPhotos(_ styles: [Style], library: [LibraryPhoto], path: (LibraryPhoto) -> String,
                           exists: (String) -> Bool) -> [Style] {
        guard !library.isEmpty else { return styles }
        return styles.enumerated().map { index, style in
            if let current = style.customWallpaperPath, exists(current) { return style }
            var style = style
            let wanted = photoID(for: style.id)
            let photo = library.first { wanted != nil && $0.unsplashID == wanted } ?? library[index % library.count]
            style.customWallpaperPath = path(photo)
            return style
        }
    }

    /// Default widget layout for a style, resolved on a grid. Widgets that can't
    /// be placed (a very small screen) are left out.
    static func layout(for id: String, columns c: Int, rows r: Int) -> [WidgetInstance] {
        let anchored = anchoredLayout(for: id)
        if anchored.isEmpty { return fillLayout(kinds: id == "work" ? workKinds : HomeStore.defaultKinds, columns: c, rows: r) }
        var kept: [WidgetInstance] = []
        for w in HomeGrid.resolved(anchored, columns: c, rows: r)
        where HomeGrid.fits(w.rect, columns: c, rows: r) && HomeGrid.isFree(w.rect, among: kept) {
            kept.append(w)
        }
        return kept
    }

    /// The preset as anchors, independent of screen size. Empty for styles that
    /// simply fill the grid from the top-left (Work and custom styles).
    static func anchoredLayout(for id: String) -> [WidgetInstance] {
        func w(_ kind: WidgetKind, _ size: WidgetSize, _ x: AxisAnchor, _ dx: Int, _ y: AxisAnchor, _ dy: Int,
               _ config: [String: String] = [:]) -> WidgetInstance {
            // Offsets are written in the old big cells (2 fine cells each).
            WidgetInstance(kind: kind, size: size, x: x, dx * 2, y: y, dy * 2, config: config)
        }
        switch id {
        case "minimal":
            // Two clusters in the bottom corners, like the reference image.
            return [
                w(.calendar, .medium, .start, 0, .end, 2, ["month": "1", "days": "1"]),
                w(.system, .small, .start, 0, .end, 0),
                w(.clock, .small, .start, 2, .end, 0, ["greeting": "0"]),
                w(.notes, .medium, .end, 0, .end, 2),
                w(.nowPlaying, .small, .end, 2, .end, 0),
                w(.weather, .small, .end, 0, .end, 0),
            ]
        case "focus":
            // One centered row: tasks | timer | calendar + note.
            return [
                w(.todo, .tall, .center, -3, .center, 0, ["title": "Today"]),
                w(.pomodoro, .large, .center, 0, .center, 0),
                w(.calendar, .tall, .center, 3, .center, 0, ["days": "1"]),
                w(.notes, .small, .center, 5, .center, -1),
            ]
        case "media":
            return [
                w(.nowPlaying, .large, .start, 0, .end, 0),
                w(.clock, .small, .start, 4, .end, 0, ["greeting": "0"]),
                w(.weather, .small, .start, 6, .end, 0),
                w(.recents, .large, .end, 0, .end, 0),
            ]
        case "gaming":
            return [
                w(.clock, .small, .start, 0, .end, 0, ["greeting": "0", "seconds": "1"]),
                w(.games, .wide, .center, 0, .end, 0),
                w(.system, .tall, .end, 0, .end, 0),
            ]
        default:
            return []
        }
    }

    /// Each built-in style's widgets by importance, for laying them out around a photo.
    static func plan(for id: String) -> [PlannedWidget]? {
        func p(_ kind: WidgetKind, _ importance: WidgetImportance, _ sizes: [WidgetSize], _ config: [String: String] = [:]) -> PlannedWidget {
            PlannedWidget(kind: kind, importance: importance, sizes: sizes, config: config)
        }
        switch id {
        case "minimal":
            return [p(.calendar, .hero, [.medium, .small], ["month": "1", "days": "1"]),
                    p(.clock, .secondary, [.small], ["greeting": "0"]),
                    p(.weather, .secondary, [.small]),
                    p(.notes, .optional, [.medium, .small]),
                    p(.nowPlaying, .optional, [.small]),
                    p(.system, .optional, [.small])]
        case "focus":
            return [p(.pomodoro, .hero, [.large, .medium]),
                    p(.todo, .secondary, [.tall, .medium], ["title": "Today"]),
                    p(.calendar, .secondary, [.tall, .medium, .small], ["days": "1"]),
                    p(.notes, .optional, [.small])]
        case "media":
            return [p(.nowPlaying, .hero, [.large, .medium]),
                    p(.recents, .secondary, [.large, .medium, .tall]),
                    p(.clock, .optional, [.small], ["greeting": "0"]),
                    p(.weather, .optional, [.small])]
        case "gaming":
            return [p(.games, .hero, [.wide, .large, .medium]),
                    p(.system, .secondary, [.tall, .small]),
                    p(.clock, .optional, [.small], ["greeting": "0", "seconds": "1"])]
        case "work":
            return [p(.mail, .hero, [.large, .medium]),
                    p(.calendar, .secondary, [.medium, .small]),
                    p(.tasks, .secondary, [.tall, .medium]),
                    p(.drive, .secondary, [.tall, .medium]),
                    p(.clock, .optional, [.small]),
                    p(.weather, .optional, [.small]),
                    p(.notes, .optional, [.small]),
                    p(.system, .optional, [.small])]
        default:
            return nil
        }
    }

    /// Default widgets placed row by row from the top-left, anchored where they land.
    /// Work is Google-first: mail, the day, tasks and files before the rest.
    static let workKinds: [WidgetKind] = [.mail, .calendar, .tasks, .drive, .clock, .weather, .notes, .system]

    private static func fillLayout(kinds: [WidgetKind], columns c: Int, rows r: Int) -> [WidgetInstance] {
        var placed: [WidgetInstance] = []
        for kind in kinds {
            for size in kind.sizes {
                if let slot = HomeGrid.firstFreeSlot(for: size, among: placed, columns: c, rows: r) {
                    var widget = WidgetInstance(kind: kind, col: slot.col, row: slot.row, size: size)
                    widget.reanchor(columns: c, rows: r)
                    placed.append(widget)
                    break
                }
            }
        }
        return placed
    }

    /// Apps added to a style's Dock on first use, when installed.
    static func dockExtras(for id: String) -> [String] {
        switch id {
        case "media": ["com.spotify.client", "com.apple.Music", "com.apple.TV", "com.apple.podcasts"]
        case "gaming": ["com.nvidia.gfnpc.mall", "com.valvesoftware.steam", "com.epicgames.EpicGamesLauncher", "com.apple.games"]
        case "focus": ["com.apple.Notes", "com.apple.reminders", "com.apple.iCal"]
        default: []
        }
    }
}

// MARK: - Store

@MainActor
final class StyleStore: ObservableObject {
    @Published var styles: [Style] { didSet { save() } }
    @Published private(set) var activeID: String

    private let fileURL: URL
    private let defaults = AppEnvironment.defaults

    init(fileURL: URL? = nil) {
        let dir = AppEnvironment.dataDirectory()
        self.fileURL = fileURL ?? dir.appendingPathComponent("styles.json")

        var loaded = (try? Data(contentsOf: self.fileURL))
            .flatMap { try? JSONDecoder().decode([Style].self, from: $0) } ?? []
        // Built-ins the user doesn't have yet (new install or new version).
        for preset in StylePresets.all where !loaded.contains(where: { $0.id == preset.id }) {
            loaded.append(preset)
        }
        styles = loaded
        activeID = AppEnvironment.defaults.string(forKey: "style.active") ?? StylePresets.defaultID
        if !loaded.contains(where: { $0.id == activeID }) { activeID = loaded[0].id }
    }

    var active: Style { style(activeID) ?? styles[0] }

    /// The Dock shape in use: announces a style switch *and* an edit of the style in use.
    var activeDockShape: AnyPublisher<DockShape, Never> {
        $styles.combineLatest($activeID)
            .compactMap { styles, id in styles.first { $0.id == id }?.dockShape }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// Gives styles without a (still existing) photo one from the library.
    func fillPhotos(from library: PhotoLibrary) {
        let filled = StylePresets.withPhotos(styles, library: library.photos, path: { library.url(of: $0).path },
                                             exists: { FileManager.default.fileExists(atPath: $0) })
        if filled != styles { styles = filled }
    }

    /// A style shown on the desktop just before it becomes the active one (the first
    /// step of an animated switch). Nothing outside the home screen changes yet.
    @Published private(set) var previewID: String?
    /// How the home screen animates to the style now shown. Set just before it changes.
    private(set) var transition: StyleTransition = .none

    var shownID: String { previewID ?? activeID }
    var shown: Style { previewID.flatMap(style) ?? active }

    /// Shows `id` on the home screen only (nil ends the preview).
    func preview(_ id: String?) {
        let target = id == activeID ? nil : id
        guard target != previewID else { return }
        let next = target.flatMap(style) ?? active
        transition = StyleTransition.between(shown, next)
        previewID = target
    }

    /// Picks the animation for the coming switch to `id`. A style already shown
    /// as a preview needs none: it's on screen.
    func prepareTransition(to id: String, animated: Bool) {
        guard let next = style(id) else { return }
        transition = animated ? StyleTransition.between(shown, next) : .none
        previewID = nil
    }

    func style(_ id: String) -> Style? { styles.first { $0.id == id } }

    func setActive(_ id: String) {
        guard style(id) != nil else { return }
        activeID = id
        defaults.set(id, forKey: "style.active")
    }

    /// Copies a style (look and rules). Returns the new id.
    @discardableResult
    func duplicate(_ id: String) -> String? {
        guard var copy = style(id) else { return nil }
        copy.id = "custom-" + UUID().uuidString.prefix(8).lowercased()
        copy.name += " Copy"
        copy.isBuiltIn = false
        styles.append(copy)
        return copy.id
    }

    func delete(_ id: String) {
        guard let s = style(id), !s.isBuiltIn else { return }
        styles.removeAll { $0.id == id }
        if activeID == id { setActive(StylePresets.defaultID) }
    }

    func update(_ id: String, _ change: (inout Style) -> Void) {
        guard let i = styles.firstIndex(where: { $0.id == id }) else { return }
        change(&styles[i])
    }

    func resetToPreset(_ id: String) {
        guard let preset = StylePresets.all.first(where: { $0.id == id }) else { return }
        update(id) { $0 = preset }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(styles) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - Color hex

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// Remembers each style's photo and reports the styles whose photo just changed
/// to a new one, so their home screens can be composed around it.
struct PhotoChanges {
    private var last: [String: String?]

    init(_ styles: [Style]) {
        last = Dictionary(styles.map { ($0.id, $0.customWallpaperPath) }, uniquingKeysWith: { a, _ in a })
    }

    mutating func changed(in styles: [Style]) -> [String] {
        var ids: [String] = []
        for style in styles {
            // A style seen for the first time (new or duplicated) brings its layout with it.
            guard let previous = last[style.id] else { last[style.id] = style.customWallpaperPath; continue }
            guard style.customWallpaperPath != previous else { continue }
            last[style.id] = style.customWallpaperPath
            if style.customWallpaperPath != nil { ids.append(style.id) }
        }
        return ids
    }
}
