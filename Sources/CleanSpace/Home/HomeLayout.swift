import SwiftUI

// MARK: - Grid model (pure, unit-tested)

struct WidgetSize: Codable, Hashable {
    var w: Int
    var h: Int

    static let small = WidgetSize(w: 2, h: 2)
    static let medium = WidgetSize(w: 4, h: 2)
    static let large = WidgetSize(w: 4, h: 4)
    static let wide = WidgetSize(w: 6, h: 2)
    static let tall = WidgetSize(w: 2, h: 4)

    var name: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .wide: "Wide"
        case .tall: "Tall"
        default: "\(w)×\(h)"
        }
    }
}

struct CellRect: Hashable {
    var col: Int, row: Int, w: Int, h: Int

    func intersects(_ o: CellRect) -> Bool {
        col < o.col + o.w && o.col < col + w && row < o.row + o.h && o.row < row + h
    }
}

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case clock, weather, calendar, reminders, system, notes, todo, workspaces, recents, inbox
    case pomodoro, nowPlaying, games

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clock: "Clock"
        case .weather: "Weather"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .system: "System"
        case .notes: "Note"
        case .todo: "To-Do"
        case .workspaces: "Workspaces"
        case .recents: "Recent"
        case .inbox: "Inbox"
        case .pomodoro: "Focus Timer"
        case .nowPlaying: "Now Playing"
        case .games: "Games"
        }
    }

    var symbol: String {
        switch self {
        case .clock: "clock"
        case .weather: "cloud.sun"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .system: "gauge.with.dots.needle.33percent"
        case .notes: "note.text"
        case .todo: "checkmark.circle"
        case .workspaces: "square.stack.3d.up"
        case .recents: "clock.arrow.circlepath"
        case .inbox: "tray.and.arrow.down"
        case .pomodoro: "timer"
        case .nowPlaying: "music.note"
        case .games: "gamecontroller"
        }
    }

    var summary: String {
        switch self {
        case .clock: "Time, date and a greeting, in any time zone."
        case .weather: "Current conditions and forecast for a city."
        case .calendar: "Upcoming events from Calendar."
        case .reminders: "Your open reminders. Click to complete."
        case .system: "CPU, memory, disk, battery and network."
        case .notes: "A sticky note."
        case .todo: "A simple checklist kept in CleanSpace."
        case .workspaces: "Launch your workspaces."
        case .recents: "Open apps and recent files."
        case .inbox: "New files in Desktop and Downloads."
        case .pomodoro: "Pomodoro timer with daily session count."
        case .nowPlaying: "What's playing in Spotify or Music, with controls."
        case .games: "All your games and game launchers."
        }
    }

    /// The first size is the default.
    var sizes: [WidgetSize] {
        switch self {
        case .clock: [.medium, .small, .wide]
        case .weather: [.small, .medium, .large]
        case .calendar: [.medium, .small, .large, .tall]
        case .reminders: [.medium, .small, .tall, .large]
        case .system: [.small, .medium, .tall]
        case .notes: [.small, .medium, .large, .tall, .wide]
        case .todo: [.tall, .small, .medium, .large]
        case .workspaces: [.medium, .large, .wide]
        case .recents: [.large, .medium, .tall]
        case .inbox: [.large, .medium, .tall]
        case .pomodoro: [.small, .large, .medium]
        case .nowPlaying: [.small, .medium, .large]
        case .games: [.wide, .medium, .large, .tall]
        }
    }
}

struct WidgetInstance: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: WidgetKind
    var col: Int
    var row: Int
    var size: WidgetSize
    /// Per-widget settings (city, time zone, note text…), all as strings.
    var config: [String: String] = [:]

    var rect: CellRect { CellRect(col: col, row: row, w: size.w, h: size.h) }

    func string(_ key: String, _ fallback: String = "") -> String { config[key] ?? fallback }
    func bool(_ key: String, _ fallback: Bool) -> Bool { config[key].map { $0 == "1" } ?? fallback }
}

enum HomeGrid {
    static func fits(_ r: CellRect, columns: Int, rows: Int) -> Bool {
        r.col >= 0 && r.row >= 0 && r.col + r.w <= columns && r.row + r.h <= rows
    }

    static func isFree(_ r: CellRect, among widgets: [WidgetInstance], ignoring id: UUID? = nil) -> Bool {
        !widgets.contains { $0.id != id && $0.rect.intersects(r) }
    }

    /// First free top-left cell for `size`, scanning row by row.
    static func firstFreeSlot(for size: WidgetSize, among widgets: [WidgetInstance],
                              columns: Int, rows: Int) -> (col: Int, row: Int)? {
        guard columns >= size.w, rows >= size.h else { return nil }
        for row in 0...(rows - size.h) {
            for col in 0...(columns - size.w) {
                if isFree(CellRect(col: col, row: row, w: size.w, h: size.h), among: widgets) {
                    return (col, row)
                }
            }
        }
        return nil
    }

    /// Re-places widgets that no longer fit (e.g. a smaller display), keeping
    /// everything that already fits exactly where it is.
    static func normalized(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> [WidgetInstance] {
        var placed: [WidgetInstance] = []
        var overflow: [WidgetInstance] = []
        for w in widgets {
            if fits(w.rect, columns: columns, rows: rows) && isFree(w.rect, among: placed) {
                placed.append(w)
            } else {
                overflow.append(w)
            }
        }
        for var w in overflow {
            if let slot = firstFreeSlot(for: w.size, among: placed, columns: columns, rows: rows) {
                (w.col, w.row) = slot
            } else if let slot = firstFreeSlot(for: .small, among: placed, columns: columns, rows: rows) {
                w.size = .small
                (w.col, w.row) = slot
            }
            placed.append(w)
        }
        return placed
    }
}

/// Converts between grid cells and points for a given screen size.
struct HomeGridMetrics {
    static let cell: CGFloat = 76
    static let gap: CGFloat = 16
    static var stride: CGFloat { cell + gap }

    let origin: CGPoint
    let columns: Int
    let rows: Int

    init(size: CGSize, top: CGFloat = 56, bottom: CGFloat = 130, side: CGFloat = 40) {
        let s = Self.stride
        columns = max(4, Int((size.width - 2 * side + Self.gap) / s))
        rows = max(4, Int((size.height - top - bottom + Self.gap) / s))
        let usedWidth = CGFloat(columns) * s - Self.gap
        origin = CGPoint(x: ((size.width - usedWidth) / 2).rounded(), y: top)
    }

    func frame(_ r: CellRect) -> CGRect {
        CGRect(x: origin.x + CGFloat(r.col) * Self.stride,
               y: origin.y + CGFloat(r.row) * Self.stride,
               width: CGFloat(r.w) * Self.stride - Self.gap,
               height: CGFloat(r.h) * Self.stride - Self.gap)
    }
}

// MARK: - Store

@MainActor
final class HomeStore: ObservableObject {
    /// The active style's widgets. Edits are written back to `layouts`.
    @Published var widgets: [WidgetInstance] = [] {
        didSet {
            guard gridKnown || layouts[activeStyleID] != nil else { return }
            layouts[activeStyleID] = widgets
            scheduleSave()
        }
    }
    @Published var isEditing = false
    @Published var showingGallery = false

    private(set) var columns = 14
    private(set) var rows = 7
    private(set) var activeStyleID = StylePresets.defaultID
    /// Presets are placed relative to the real screen, so wait until it's known.
    private var gridKnown = false
    /// Every style's layout, keyed by style id.
    private(set) var layouts: [String: [WidgetInstance]] = [:]
    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    static let defaultKinds: [WidgetKind] = [.clock, .weather, .system, .calendar, .reminders, .todo, .notes, .inbox]

    private struct HomeFile: Codable { var layouts: [String: [WidgetInstance]] }

    init(fileURL: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CleanSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("home.json")
        if let data = try? Data(contentsOf: self.fileURL) {
            if let file = try? JSONDecoder().decode(HomeFile.self, from: data) {
                layouts = file.layouts
            } else if let legacy = try? JSONDecoder().decode([WidgetInstance].self, from: data) {
                layouts = ["work": legacy]   // pre-Styles layout becomes the Work style
            }
        }
        widgets = layouts[activeStyleID] ?? []
    }

    /// A style's saved layout, or its preset if it has never been shown.
    func layout(for styleID: String) -> [WidgetInstance] {
        layouts[styleID] ?? StylePresets.layout(for: styleID, columns: columns, rows: rows)
    }

    /// Swaps in another style's layout. Wrap in `withAnimation` for a crossfade.
    func activate(styleID: String) {
        guard styleID != activeStyleID || widgets.isEmpty else { return }
        isEditing = false
        showingGallery = false
        activeStyleID = styleID
        widgets = gridKnown ? layout(for: styleID) : (layouts[styleID] ?? [])
    }

    /// Restores the active style's preset widgets.
    func resetToPreset() {
        widgets = StylePresets.layout(for: activeStyleID, columns: columns, rows: rows)
    }

    /// Starts a new style's layout as a copy of another's (fresh widget ids).
    func copyLayout(from source: String, to target: String) {
        layouts[target] = layout(for: source).map { var w = $0; w.id = UUID(); return w }
        scheduleSave()
    }

    /// First city configured in any weather widget (for the taskbar).
    var weatherCity: (city: String, fahrenheit: Bool)? {
        let all = layouts.values.flatMap { $0 } + widgets
        guard let w = all.first(where: { $0.kind == .weather && !$0.string("city").isEmpty }) else { return nil }
        return (w.string("city"), w.string("units", "c") == "f")
    }

    /// Called by the home screen when the display size is known or changes.
    func updateGrid(columns: Int, rows: Int) {
        let first = !gridKnown
        guard first || columns != self.columns || rows != self.rows else { return }
        self.columns = columns
        self.rows = rows
        gridKnown = true
        if first && layouts[activeStyleID] == nil {
            widgets = layout(for: activeStyleID)
            return
        }
        let normalized = HomeGrid.normalized(widgets, columns: columns, rows: rows)
        if normalized != widgets { widgets = normalized }
    }

    func resetLayout(kinds: [WidgetKind]) {
        var result: [WidgetInstance] = []
        for kind in kinds {
            for size in kind.sizes {
                if let slot = HomeGrid.firstFreeSlot(for: size, among: result, columns: columns, rows: rows) {
                    result.append(WidgetInstance(kind: kind, col: slot.col, row: slot.row, size: size))
                    break
                }
            }
        }
        widgets = result
    }

    @discardableResult
    func add(_ kind: WidgetKind) -> Bool {
        for size in kind.sizes {
            if let slot = HomeGrid.firstFreeSlot(for: size, among: widgets, columns: columns, rows: rows) {
                widgets.append(WidgetInstance(kind: kind, col: slot.col, row: slot.row, size: size))
                return true
            }
        }
        return false
    }

    func remove(_ id: UUID) { widgets.removeAll { $0.id == id } }

    /// Moves a widget if the target cells are on screen and free.
    @discardableResult
    func move(_ id: UUID, col: Int, row: Int) -> Bool {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return false }
        let size = widgets[i].size
        let col = min(max(0, col), columns - size.w)
        let row = min(max(0, row), rows - size.h)
        let target = CellRect(col: col, row: row, w: size.w, h: size.h)
        guard HomeGrid.fits(target, columns: columns, rows: rows),
              HomeGrid.isFree(target, among: widgets, ignoring: id) else { return false }
        widgets[i].col = col
        widgets[i].row = row
        return true
    }

    /// Resizes in place, or moves to the first spot with room.
    @discardableResult
    func resize(_ id: UUID, to size: WidgetSize) -> Bool {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return false }
        let inPlace = CellRect(col: widgets[i].col, row: widgets[i].row, w: size.w, h: size.h)
        if HomeGrid.fits(inPlace, columns: columns, rows: rows),
           HomeGrid.isFree(inPlace, among: widgets, ignoring: id) {
            widgets[i].size = size
            return true
        }
        let others = widgets.filter { $0.id != id }
        guard let slot = HomeGrid.firstFreeSlot(for: size, among: others, columns: columns, rows: rows) else { return false }
        widgets[i].size = size
        (widgets[i].col, widgets[i].row) = slot
        return true
    }

    // MARK: Per-widget config

    func set(_ id: UUID, _ key: String, _ value: String?) {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return }
        widgets[i].config[key] = value
    }

    func binding(_ id: UUID, _ key: String, default fallback: String = "") -> Binding<String> {
        Binding(get: { [weak self] in self?.widgets.first { $0.id == id }?.config[key] ?? fallback },
                set: { [weak self] in self?.set(id, key, $0) })
    }

    func boolBinding(_ id: UUID, _ key: String, default fallback: Bool) -> Binding<Bool> {
        Binding(get: { [weak self] in self?.widgets.first { $0.id == id }?.bool(key, fallback) ?? fallback },
                set: { [weak self] in self?.set(id, key, $0 ? "1" : "0") })
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard let data = try? JSONEncoder().encode(HomeFile(layouts: layouts)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
