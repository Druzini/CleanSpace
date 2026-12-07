import SwiftUI

// MARK: - Building blocks

enum WidgetLook: String, Codable, CaseIterable, Identifiable {
    case glass, frost, dark, light, neon
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum DockShape: String, Codable, CaseIterable, Identifiable {
    case floating, taskbar, autoHide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .floating: "Floating"
        case .taskbar: "Taskbar"
        case .autoHide: "Auto-hide"
        }
    }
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
    var font: StyleFont
    var headline: Headline
    var dockShape: DockShape
    var hideMenuBar: Bool
    var blockedApps: [String] = []
    var blockMode: BlockMode = .hide
    var isBuiltIn = false

    var accent: Color { Color(hex: accentHex) ?? .accentColor }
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
              headline: .weekday, dockShape: .taskbar, hideMenuBar: true, isBuiltIn: true),
        Style(id: "focus", name: "Focus", symbol: "brain.head.profile",
              tagline: "Study mode: a timer, your tasks, no distractions.",
              wallpaper: .sage, dim: 0, look: .frost, accentHex: "#2E9E5B", font: .rounded,
              headline: .greeting, dockShape: .autoHide, hideMenuBar: true,
              blockedApps: distractions, blockMode: .hide, isBuiltIn: true),
        Style(id: "media", name: "Media", symbol: "play.tv",
              tagline: "Sit back. Watch and listen.",
              wallpaper: .cinema, dim: 0, look: .dark, accentHex: "#FF375F", font: .rounded,
              headline: .none, dockShape: .floating, hideMenuBar: true, isBuiltIn: true),
        Style(id: "gaming", name: "Gaming", symbol: "gamecontroller",
              tagline: "Your games, front and center.",
              wallpaper: .neonGrid, dim: 0, look: .neon, accentHex: "#00E5FF", font: .mono,
              headline: .none, dockShape: .floating, hideMenuBar: true, isBuiltIn: true),
        Style(id: "work", name: "Work", symbol: "briefcase",
              tagline: "Everything you need for the day.",
              wallpaper: .skyPaper, dim: 0, look: .glass, accentHex: "#0A84FF", font: .standard,
              headline: .none, dockShape: .floating, hideMenuBar: false, isBuiltIn: true),
    ]

    static let defaultID = "minimal"

    /// Default widget layout for a style, placed relative to the grid size.
    static func layout(for id: String, columns c: Int, rows r: Int) -> [WidgetInstance] {
        func w(_ kind: WidgetKind, _ size: WidgetSize, _ col: Int, _ row: Int, _ config: [String: String] = [:]) -> WidgetInstance {
            WidgetInstance(kind: kind, col: col, row: row, size: size, config: config)
        }
        let mid = max(0, (c - 4) / 2)
        let items: [WidgetInstance]
        switch id {
        case "minimal":
            items = [
                w(.calendar, .medium, 0, r - 4, ["month": "1", "days": "1"]),
                w(.system, .small, 0, r - 2),
                w(.clock, .small, 2, r - 2, ["greeting": "0"]),
                w(.notes, .medium, c - 4, r - 4),
                w(.nowPlaying, .small, c - 4, r - 2),
                w(.weather, .small, c - 2, r - 2),
            ]
        case "focus":
            items = [
                w(.pomodoro, .large, mid, 1),
                w(.todo, .tall, mid - 3, 1, ["title": "Today"]),
                w(.calendar, .tall, mid + 5, 1, ["days": "1"]),
                w(.notes, .small, mid + 7, 1),
            ]
        case "media":
            items = [
                w(.nowPlaying, .large, 0, r - 4),
                w(.clock, .small, 4, r - 2, ["greeting": "0"]),
                w(.weather, .small, 6, r - 2),
                w(.recents, .tall, c - 2, r - 4),
            ]
        case "gaming":
            items = [
                w(.games, .wide, mid - 1, r - 2),
                w(.system, .tall, c - 2, r - 4),
                w(.clock, .small, 0, r - 2, ["greeting": "0", "seconds": "1"]),
            ]
        default:
            var placed: [WidgetInstance] = []
            for kind in HomeStore.defaultKinds {
                for size in kind.sizes {
                    if let slot = HomeGrid.firstFreeSlot(for: size, among: placed, columns: c, rows: r) {
                        placed.append(w(kind, size, slot.col, slot.row))
                        break
                    }
                }
            }
            return placed
        }
        // On small screens a preset may not have room for everything; leave out what can't be placed.
        return HomeGrid.normalized(items, columns: c, rows: r).filter { HomeGrid.fits($0.rect, columns: c, rows: r) }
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
    private let defaults = UserDefaults.standard

    init(fileURL: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CleanSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("styles.json")

        var loaded = (try? Data(contentsOf: self.fileURL))
            .flatMap { try? JSONDecoder().decode([Style].self, from: $0) } ?? []
        // Built-ins the user doesn't have yet (new install or new version).
        for preset in StylePresets.all where !loaded.contains(where: { $0.id == preset.id }) {
            loaded.append(preset)
        }
        styles = loaded
        activeID = UserDefaults.standard.string(forKey: "style.active") ?? StylePresets.defaultID
        if !loaded.contains(where: { $0.id == activeID }) { activeID = loaded[0].id }
    }

    var active: Style { style(activeID) ?? styles[0] }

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
