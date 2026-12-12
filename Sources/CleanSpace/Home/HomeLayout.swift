import SwiftUI

// MARK: - Grid model (pure, unit-tested)

struct WidgetSize: Codable, Hashable {
    var w: Int
    var h: Int

    // In grid cells of 46 pt (each old 92-pt cell is 2×2 of these).
    static let small = WidgetSize(w: 4, h: 4)
    static let medium = WidgetSize(w: 8, h: 4)
    static let large = WidgetSize(w: 8, h: 8)
    static let wide = WidgetSize(w: 12, h: 4)
    static let tall = WidgetSize(w: 4, h: 8)
    /// Smallest size a widget can be stretched to.
    static let minimum = small

    /// The size in the old big cells, which the widget views' designs branch on
    /// (small = 2×2, large = 4×4…).
    var design: WidgetSize { WidgetSize(w: max(1, w / 2), h: max(1, h / 2)) }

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
    case pomodoro, nowPlaying, games, mail
    case tasks, drive, keep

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
        case .mail: "Gmail"
        case .tasks: "Google Tasks"
        case .drive: "Drive"
        case .keep: "Google Keep"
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
        case .mail: "envelope"
        case .tasks: "checkmark.circle"
        case .drive: "externaldrive"
        case .keep: "note.text"
        }
    }

    var summary: String {
        switch self {
        case .clock: "Time, date and a greeting, in any time zone."
        case .weather: "Current conditions and forecast for a city."
        case .calendar: "Upcoming events from Calendar."
        case .reminders: "Your open reminders. Click to complete."
        case .system: "CPU, memory, disk, battery, network and the busiest apps."
        case .notes: "A sticky note."
        case .todo: "A simple checklist kept in CleanSpace."
        case .workspaces: "Launch your workspaces."
        case .recents: "Open apps and recent files."
        case .inbox: "New files in Desktop and Downloads."
        case .pomodoro: "Pomodoro timer with daily session count."
        case .nowPlaying: "What's playing in Spotify or Music, with controls."
        case .games: "All your games and game launchers."
        case .mail: "Unread Gmail from your Google account, Apple Mail, or Gmail open in your browser."
        case .tasks: "Your Google Tasks. Check them off and add new ones."
        case .drive: "Recent files and storage from Google Drive."
        case .keep: "Your pinned and latest notes and lists from Google Keep."
        }
    }

    /// The first size is the default.
    var sizes: [WidgetSize] {
        switch self {
        case .clock: [.medium, .small, .wide]
        case .weather: [.small, .medium, .large, .tall]
        case .calendar: [.medium, .small, .large, .tall]
        case .reminders: [.medium, .small, .tall, .large]
        case .system: [.small, .medium, .tall, .large]
        case .notes: [.small, .medium, .large, .tall, .wide]
        case .todo: [.tall, .small, .medium, .large]
        case .workspaces: [.medium, .large, .wide]
        case .recents: [.large, .medium, .tall]
        case .inbox: [.large, .medium, .tall]
        case .pomodoro: [.small, .large, .medium]
        case .nowPlaying: [.small, .medium, .large]
        case .games: [.wide, .medium, .large, .tall]
        case .mail: [.medium, .small, .large, .tall]
        case .tasks: [.tall, .medium, .large, .small]
        case .drive: [.tall, .medium, .large, .small]
        case .keep: [.tall, .medium, .large, .small]
        }
    }
}

/// Where a widget is pinned. Positions are stored relative to an anchor, so a
/// layout keeps its shape on any screen size: a widget in the bottom-right
/// corner stays in the bottom-right corner.
enum AxisAnchor: String, Codable, Hashable {
    case start, center, end

    /// Cell position for an item of `length` cells, `offset` cells from this anchor.
    func position(offset: Int, length: Int, count: Int) -> Int {
        switch self {
        case .start: offset
        case .end: count - length - offset
        // Centred items sit on an even cell, so layouts made on the old big cells
        // (doubled) land exactly where they were.
        case .center: Self.centre(length: length, count: count) + offset
        }
    }

    static func centre(length: Int, count: Int) -> Int { ((count - length) / 4) * 2 }

    /// The anchor nearest to an item, by which third of the axis its middle is in.
    static func nearest(position: Int, length: Int, count: Int) -> (AxisAnchor, Int) {
        let mid = Double(position) + Double(length) / 2
        let third = Double(count) / 3
        if mid < third { return (.start, position) }
        if mid > 2 * third { return (.end, count - length - position) }
        return (.center, position - centre(length: length, count: count))
    }
}

struct WidgetInstance: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: WidgetKind
    /// Resolved cell position on the current grid.
    var col: Int
    var row: Int
    var size: WidgetSize
    /// Per-widget settings (city, time zone, note text…), all as strings.
    var config: [String: String] = [:]
    /// The intent behind `col`/`row`: anchor and offset (in cells) on each axis.
    var anchorX: AxisAnchor = .start
    var anchorY: AxisAnchor = .start
    var offsetX = 0
    var offsetY = 0
    /// Stored only when true, so older files (and unlocked widgets) leave it out.
    private var locked: Bool?
    /// The user chose this size (stretched it or picked it in the Size menu):
    /// Arrange and composition keep it.
    var sizeLocked: Bool {
        get { locked ?? false }
        set { locked = newValue ? true : nil }
    }

    init(id: UUID = UUID(), kind: WidgetKind, col: Int, row: Int, size: WidgetSize, config: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.col = col
        self.row = row
        self.size = size
        self.config = config
        offsetX = col
        offsetY = row
    }

    /// A widget pinned to an anchor. `col`/`row` are filled in by `resolve`.
    init(kind: WidgetKind, size: WidgetSize, x: AxisAnchor, _ dx: Int, y: AxisAnchor, _ dy: Int,
         config: [String: String] = [:]) {
        self.init(kind: kind, col: 0, row: 0, size: size, config: config)
        anchorX = x; offsetX = dx
        anchorY = y; offsetY = dy
    }

    var rect: CellRect { CellRect(col: col, row: row, w: size.w, h: size.h) }

    /// Every cell value times `k` (used to move layouts onto a finer grid).
    func scaled(by k: Int) -> WidgetInstance {
        var w = self
        w.col *= k; w.row *= k
        w.size = WidgetSize(w: size.w * k, h: size.h * k)
        w.offsetX *= k; w.offsetY *= k
        return w
    }

    func string(_ key: String, _ fallback: String = "") -> String { config[key] ?? fallback }
    func bool(_ key: String, _ fallback: Bool) -> Bool { config[key].map { $0 == "1" } ?? fallback }

    /// Places the widget on a grid from its anchor (clamped to the grid).
    mutating func resolve(columns: Int, rows: Int) {
        col = min(max(0, anchorX.position(offset: offsetX, length: size.w, count: columns)), max(0, columns - size.w))
        row = min(max(0, anchorY.position(offset: offsetY, length: size.h, count: rows)), max(0, rows - size.h))
    }

    /// Re-derives the anchor from the current position (after a drag or resize).
    mutating func reanchor(columns: Int, rows: Int) {
        (anchorX, offsetX) = AxisAnchor.nearest(position: col, length: size.w, count: columns)
        (anchorY, offsetY) = AxisAnchor.nearest(position: row, length: size.h, count: rows)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, col, row, size, config, anchorX, anchorY, offsetX, offsetY
        case locked = "sizeLocked"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(WidgetKind.self, forKey: .kind)
        col = try c.decode(Int.self, forKey: .col)
        row = try c.decode(Int.self, forKey: .row)
        size = try c.decode(WidgetSize.self, forKey: .size)
        config = try c.decodeIfPresent([String: String].self, forKey: .config) ?? [:]
        // Layouts saved before anchors were pinned to the top-left corner.
        anchorX = try c.decodeIfPresent(AxisAnchor.self, forKey: .anchorX) ?? .start
        anchorY = try c.decodeIfPresent(AxisAnchor.self, forKey: .anchorY) ?? .start
        offsetX = try c.decodeIfPresent(Int.self, forKey: .offsetX) ?? col
        offsetY = try c.decodeIfPresent(Int.self, forKey: .offsetY) ?? row
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked)
    }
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

    /// Resolves every widget's anchor on this grid, then fixes any collisions.
    static func resolved(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> [WidgetInstance] {
        let placed = widgets.map { w -> WidgetInstance in var w = w; w.resolve(columns: columns, rows: rows); return w }
        return normalized(placed, columns: columns, rows: rows)
    }

    /// Re-places widgets that no longer fit (e.g. a smaller display), keeping
    /// everything that already fits exactly where it is.
    static func normalized(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> [WidgetInstance] {
        var current = widgets
        // When the grid can't hold everyone, the biggest widget gives up a size and
        // everything is placed again; widgets never overlap unless even that runs out.
        for _ in 0..<(widgets.count * 8 + 1) {
            if let placed = place(current, columns: columns, rows: rows) { return placed }
            guard let i = current.indices.filter({ current[$0].size != .small })
                    .max(by: { current[$0].size.w * current[$0].size.h < current[$1].size.w * current[$1].size.h }) else { break }
            current[i].size = smaller(than: current[i])
            // A size forced by the screen is no longer the user's choice: Arrange may grow it again.
            current[i].sizeLocked = false
        }
        return placeOverlapping(current, columns: columns, rows: rows)
    }

    /// The next size down for a widget: its kind's next smaller size, else small.
    private static func smaller(than w: WidgetInstance) -> WidgetSize {
        let area = w.size.w * w.size.h
        return w.kind.sizes.filter { $0.w * $0.h < area && $0.w <= w.size.w && $0.h <= w.size.h }
            .max { $0.w * $0.h < $1.w * $1.h } ?? .small
    }

    /// Keeps what fits where it is and finds room for the rest; nil if something has no room.
    private static func place(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> [WidgetInstance]? {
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
            guard let slot = firstFreeSlot(for: w.size, among: placed, columns: columns, rows: rows) else { return nil }
            (w.col, w.row) = slot
            placed.append(w)
        }
        return placed
    }

    /// The old last resort for a grid too small for everyone even at the smallest size.
    private static func placeOverlapping(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> [WidgetInstance] {
        var placed: [WidgetInstance] = []
        for var w in widgets {
            if !(fits(w.rect, columns: columns, rows: rows) && isFree(w.rect, among: placed)),
               let slot = firstFreeSlot(for: w.size, among: placed, columns: columns, rows: rows) {
                (w.col, w.row) = slot
            }
            w.col = min(max(0, w.col), max(0, columns - w.size.w))
            w.row = min(max(0, w.row), max(0, rows - w.size.h))
            placed.append(w)
        }
        return placed
    }
}

/// Converts between grid cells and points for a given screen size.
///
/// The screen is split into zones: the menu bar (when shown), the headline,
/// the widget grid and the Dock. Widgets live only in the grid zone, so they
/// can never cover the headline or sit under the Dock.
struct HomeGridMetrics: Equatable {
    static let cell: CGFloat = 30
    static let gap: CGFloat = 16
    static var stride: CGFloat { cell + gap }
    /// Smallest size treated as a real screen. Windows report tiny sizes while
    /// they're being set up; a layout placed then would be wrong everywhere.
    static let minimumScreen = CGSize(width: 640, height: 480)

    let origin: CGPoint
    let columns: Int
    let rows: Int
    /// Top of the headline, when the style has one.
    var headlineTop: CGFloat

    init(size: CGSize, top: CGFloat = 56, bottom: CGFloat = 130, side: CGFloat = 40) {
        // Counts are always even: two fine cells per old 92-pt cell, so the grid
        // (and everything anchored to it) sits exactly where the old one did.
        let s = Self.stride, pair = 2 * s
        columns = 2 * max(4, Int((size.width - 2 * side + Self.gap) / pair))
        rows = 2 * max(4, Int((size.height - top - bottom + Self.gap) / pair))
        let usedWidth = CGFloat(columns) * s - Self.gap
        origin = CGPoint(x: ((size.width - usedWidth) / 2).rounded(), y: top)
        headlineTop = top
    }

    /// Zones for a style: menu bar, headline and Dock space are kept clear.
    init(size: CGSize, style: Style) {
        let zones = Self.zones(size: size, style: style)
        self.init(size: size, top: zones.gridTop, bottom: zones.bottom)
        headlineTop = zones.headlineTop
    }

    static func isUsable(_ size: CGSize) -> Bool {
        size.width >= minimumScreen.width && size.height >= minimumScreen.height
    }

    /// Height of each headline kind, matching HeadlineView's type sizes.
    static func headlineHeight(_ headline: Headline) -> CGFloat {
        switch headline {
        case .none: 0
        case .weekday: 96
        case .greeting: 104
        }
    }

    static func zones(size: CGSize, style: Style) -> (headlineTop: CGFloat, gridTop: CGFloat, bottom: CGFloat) {
        let menuBar: CGFloat = style.hideMenuBar ? 0 : 24
        let top = menuBar + 32
        let headlineTop = max(top, (size.height * 0.09).rounded())
        let gridTop = style.headline == .none ? top : headlineTop + headlineHeight(style.headline) + 28
        let bottom: CGFloat = style.dockShape == .autoHide ? 40 : 112
        return (headlineTop, gridTop, bottom)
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
    @Published var isEditing = false {
        // Leaving edit mode (Esc, Done, a style switch) closes a drag whose gesture was cancelled.
        didSet { if !isEditing { endEdit() } }
    }
    @Published var showingGallery = false

    private(set) var columns = 28
    private(set) var rows = 14
    private(set) var activeStyleID = StylePresets.defaultID
    /// Presets are placed relative to the real screen, so wait until it's known.
    private var gridKnown = false
    /// Every style's layout, keyed by style id.
    private(set) var layouts: [String: [WidgetInstance]] = [:]
    /// Styles whose layout the composer made. A manual change takes a style out,
    /// so its layout is only re-anchored, not remade, when the screen changes.
    private(set) var autoComposed: Set<String> = []
    /// Styles waiting for their photo's analysis before they can be composed.
    private var pendingCompose: Set<String> = []
    /// The layouts were saved before composition existed: every photo style is
    /// composed once, as its analysis becomes ready. Saved (as a missing key) until done.
    private var composeOnce = false
    /// Styles the user edited by hand since launch; the one-time compose leaves them be.
    private var editedByHand: Set<String> = []
    /// The shape the composer chose last, per style (nil: it fell back to SmartLayout). For review sheets.
    private(set) var lastComposition: [String: Composition?] = [:]
    /// The photo map for a style; tests replace it. Nil uses `wallpaperMap(for:)`.
    var mapProvider: ((Style) -> WallpaperMap?)?
    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    nonisolated static let defaultKinds: [WidgetKind] = [.clock, .weather, .system, .calendar, .reminders, .todo, .notes, .inbox]

    /// `version` 2 added anchors. Older files may hold layouts that were placed
    /// before the screen size was known (see `migrate`).
    private struct HomeFile: Codable {
        var layouts: [String: [WidgetInstance]]
        var version: Int?
        /// Styles whose layout the composer made (and may remake); added later, so optional.
        var autoComposed: [String]?
    }
    static let fileVersion = 3

    /// The screen the layout is shown on; nil until the home screen reports it.
    private(set) var screenSize: CGSize?
    /// Resolves style ids to styles (for per-style zones). Set by AppState.
    var styleLookup: (String) -> Style? = { id in StylePresets.all.first { $0.id == id } }

    init(fileURL: URL? = nil) {
        let dir = AppEnvironment.dataDirectory()
        self.fileURL = fileURL ?? dir.appendingPathComponent("home.json")
        if let data = try? Data(contentsOf: self.fileURL) {
            if let file = try? JSONDecoder().decode(HomeFile.self, from: data) {
                layouts = file.layouts
                autoComposed = Set(file.autoComposed ?? [])
                composeOnce = file.autoComposed == nil
                let version = file.version ?? 1
                // v3: cells halved. Doubling first, so v1's fresh presets (already fine) aren't doubled.
                if version < 3 { layouts = layouts.mapValues { $0.map { $0.scaled(by: 2) } } }
                if version < 2 { layouts = Self.migrate(layouts) }
            } else if let legacy = try? JSONDecoder().decode([WidgetInstance].self, from: data) {
                layouts = ["work": legacy.map { $0.scaled(by: 2) }]   // pre-Styles layout becomes the Work style
                composeOnce = true
            }
        }
        widgets = layouts[activeStyleID] ?? []
    }

    /// Version 1 placed built-in presets before the screen size was known, so
    /// they ended up squeezed into the top-left corner. Built-in layouts the
    /// user never changed (same widgets as the preset) go back to the preset,
    /// which is now anchored; their settings (note text, city…) carry over.
    static func migrate(_ old: [String: [WidgetInstance]]) -> [String: [WidgetInstance]] {
        var result = old
        for preset in StylePresets.all {
            guard let saved = old[preset.id] else { continue }
            let fresh = StylePresets.anchoredLayout(for: preset.id)
            guard saved.map(\.kind.rawValue).sorted() == fresh.map(\.kind.rawValue).sorted() else { continue }
            var pool = saved
            result[preset.id] = fresh.map { widget in
                var w = widget
                if let i = pool.firstIndex(where: { $0.kind == w.kind }) {
                    w.config.merge(pool[i].config) { _, user in user }
                    w.id = pool[i].id
                    pool.remove(at: i)
                }
                return w
            }
        }
        return result
    }

    /// A style's saved layout, or its preset, resolved on that style's grid.
    func layout(for styleID: String) -> [WidgetInstance] {
        let grid = grid(for: styleID)
        if let saved = layouts[styleID] {
            return HomeGrid.resolved(saved, columns: grid.columns, rows: grid.rows)
        }
        return StylePresets.layout(for: styleID, columns: grid.columns, rows: grid.rows)
    }

    /// How busy the style's wallpaper is behind each cell of its grid (all calm
    /// for gradients, built-in scenes and photos not analysed yet).
    func busyMap(for style: Style) -> BusyMap {
        let size = screenSize ?? previewScreen
        let metrics = HomeGridMetrics(size: size, style: style)
        if let path = style.customWallpaperPath, let a = PhotoAnalysisIndex.shared.analysis(atPath: path), let aspect = a.aspect {
            return .from(a, photoAspect: aspect, screen: size, metrics: metrics)
        }
        return .empty(columns: metrics.columns, rows: metrics.rows)
    }

    /// The photo's masses and light on the style's grid; nil for gradients,
    /// built-in scenes and photos not analysed yet.
    func wallpaperMap(for style: Style) -> WallpaperMap? {
        guard let path = style.customWallpaperPath, let a = PhotoAnalysisIndex.shared.analysis(atPath: path),
              a.mass != nil else { return nil }
        let size = screenSize ?? previewScreen
        return .from(a, screen: size, metrics: HomeGridMetrics(size: size, style: style))
    }

    /// The headline's centre in screen points, over the open light of the photo;
    /// nil keeps it centred on the screen.
    func headlineCenter(for style: Style) -> CGFloat? {
        guard style.headline != .none, let map = wallpaperMap(for: style),
              let fraction = map.headlineCenter(avoiding: storedLayout(for: style.id).map(\.rect)) else { return nil }
        let metrics = HomeGridMetrics(size: screenSize ?? previewScreen, style: style)
        let width = CGFloat(metrics.columns) * HomeGridMetrics.stride - HomeGridMetrics.gap
        return metrics.origin.x + CGFloat(fraction) * width
    }

    /// Moves the current widgets into the wallpaper's quiet areas (same widgets,
    /// same settings; sizes may shrink to fit).
    func arrangeAroundWallpaper() {
        guard !compose(styleID: activeStyleID), let style = styleLookup(activeStyleID) else { return }
        widgets = SmartLayout.arrange(SmartLayout.plan(from: widgets), busy: busyMap(for: style))
    }

    /// The style's own widget set, laid out fresh around its wallpaper.
    func arrangeStylePlan() {
        guard let style = styleLookup(activeStyleID) else { return }
        let plan = StylePresets.plan(for: activeStyleID) ?? SmartLayout.plan(from: widgets)
        let busy = busyMap(for: style)
        if let map = photoMap(for: style) {
            let composition = Composer.compose(plan, map: map, busy: busy)
            lastComposition[activeStyleID] = composition
            widgets = composition?.widgets ?? Composer.fallback(plan, map: map, busy: busy)
            autoComposed.insert(activeStyleID)
            scheduleSave()
        } else {
            widgets = SmartLayout.arrange(plan, busy: busy)
        }
    }

    /// Where a plan's widgets go on a style's photo, without changing anything.
    func arrangement(of plan: [PlannedWidget], for style: Style) -> [WidgetInstance] {
        let busy = busyMap(for: style)
        guard let map = photoMap(for: style) else { return SmartLayout.arrange(plan, busy: busy) }
        return Composer.compose(plan, map: map, busy: busy)?.widgets ?? Composer.fallback(plan, map: map, busy: busy)
    }

    /// A new style's widgets, made by the composer (so a new photo may move them).
    func install(_ widgets: [WidgetInstance], for styleID: String, composed: Bool = true) {
        layouts[styleID] = widgets
        if composed { autoComposed.insert(styleID) }
        scheduleSave()
    }

    private func photoMap(for style: Style) -> WallpaperMap? {
        mapProvider.map { $0(style) } ?? wallpaperMap(for: style)
    }

    /// Lays the style's current widgets out as a composition on its photo.
    /// Returns false (and changes nothing) when there's no analysed photo; a photo
    /// still being analysed is composed by `analysisArrived()`.
    @discardableResult
    func compose(styleID: String) -> Bool {
        guard let style = styleLookup(styleID) else { return false }
        guard let map = photoMap(for: style) else {
            if style.customWallpaperPath != nil { pendingCompose.insert(styleID) }
            return false
        }
        let current = styleID == activeStyleID ? widgets : layout(for: styleID)
        let plan = SmartLayout.plan(from: current)
        let busy = busyMap(for: style)
        // A user's widget is never deleted: a layout that can't hold all of them
        // falls back, and if that can't either, the current layout stays.
        let everyone = Set(current.map(\.id))
        let holdsEveryone = { (layout: [WidgetInstance]) in Set(layout.map(\.id)) == everyone }
        var composition = Composer.compose(plan, map: map, busy: busy)
        if let c = composition, !holdsEveryone(c.widgets) { composition = nil }
        let fallback = composition == nil ? Composer.fallback(plan, map: map, busy: busy) : []
        pendingCompose.remove(styleID)
        guard let result = composition?.widgets ?? (holdsEveryone(fallback) ? fallback : nil) else { return false }
        lastComposition[styleID] = composition
        autoComposed.insert(styleID)
        if styleID == activeStyleID { widgets = result } else { layouts[styleID] = result }
        scheduleSave()
        return true
    }

    /// The user changed the layout by hand: keep it until the next photo or Arrange.
    private func markManual() {
        autoComposed.remove(activeStyleID)
        pendingCompose.remove(activeStyleID)
        editedByHand.insert(activeStyleID)
    }

    /// A photo's analysis finished: compose the styles that were waiting for it.
    func analysisArrived() {
        if composeOnce {
            for id in Set(layouts.keys).union([activeStyleID]).subtracting(editedByHand)
            where styleLookup(id)?.customWallpaperPath != nil && !autoComposed.contains(id) {
                pendingCompose.insert(id)
            }
        }
        for id in pendingCompose.sorted() { compose(styleID: id) }
        if composeOnce && pendingCompose.isEmpty {
            composeOnce = false
            scheduleSave()
        }
    }

    /// The style's layout as last stored (no re-resolving), for pages kept in the background.
    func storedLayout(for styleID: String) -> [WidgetInstance] {
        styleID == activeStyleID ? widgets : (layouts[styleID] ?? layout(for: styleID))
    }

    /// Gives every style a stored layout (presets get fixed widget ids), so pages
    /// kept alive for other styles show the same widgets every time they're drawn.
    func storePresetLayouts(for styleIDs: [String]) {
        guard screenSize != nil else { return }
        var changed = false
        for id in styleIDs where layouts[id] == nil {
            layouts[id] = layout(for: id)
            changed = true
        }
        if changed { scheduleSave() }
    }

    /// Grid size a style gets on the current screen (styles differ: headline, menu bar, Dock).
    func grid(for styleID: String) -> (columns: Int, rows: Int) {
        guard let size = screenSize, let style = styleLookup(styleID) else { return (columns, rows) }
        let m = HomeGridMetrics(size: size, style: style)
        return (m.columns, m.rows)
    }

    /// Screen size used for previews (the real one once known).
    var previewScreen: CGSize { screenSize ?? CGSize(width: 1440, height: 900) }

    /// Swaps in another style's layout. Wrap in `withAnimation` for a crossfade.
    func activate(styleID: String) {
        guard styleID != activeStyleID || widgets.isEmpty else { return }
        isEditing = false
        showingGallery = false
        activeStyleID = styleID
        let grid = grid(for: styleID)
        columns = grid.columns
        rows = grid.rows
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

    /// The first weather widget's place and units (for the taskbar); automatic when there's none.
    var weatherSetting: (source: WeatherSource, fahrenheit: Bool) {
        let all = layouts.values.flatMap { $0 } + widgets
        let w = all.first(where: { $0.kind == .weather && !$0.string("city").isEmpty }) ?? all.first(where: { $0.kind == .weather })
        return (WeatherSource(city: w?.string("city") ?? ""), WeatherUnits.fahrenheit(setting: w?.string("units") ?? ""))
    }

    /// Called by the home screen with its real size. Tiny sizes (a window
    /// still being set up) are ignored so nothing is placed on a bogus grid.
    func updateScreen(_ size: CGSize) {
        guard HomeGridMetrics.isUsable(size) else { return }
        screenSize = size
        let grid = grid(for: activeStyleID)
        updateGrid(columns: grid.columns, rows: grid.rows)
    }

    /// Sets the grid and re-places widgets from their anchors.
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
        // The photo is cropped differently now: a composed layout is made again.
        if !first, autoComposed.contains(activeStyleID), compose(styleID: activeStyleID) { return }
        let resolved = HomeGrid.resolved(widgets, columns: columns, rows: rows)
        if resolved != widgets { widgets = resolved }
    }

    func resetLayout(kinds: [WidgetKind]) {
        var result: [WidgetInstance] = []
        for kind in kinds {
            for size in kind.sizes {
                if let slot = HomeGrid.firstFreeSlot(for: size, among: result, columns: columns, rows: rows) {
                    var w = WidgetInstance(kind: kind, col: slot.col, row: slot.row, size: size)
                    w.reanchor(columns: columns, rows: rows)
                    result.append(w)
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
                var w = WidgetInstance(kind: kind, col: slot.col, row: slot.row, size: size)
                w.reanchor(columns: columns, rows: rows)
                widgets.append(w)
                markManual()
                return true
            }
        }
        return false
    }

    func remove(_ id: UUID) {
        widgets.removeAll { $0.id == id }
        markManual()
    }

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
        widgets[i].reanchor(columns: columns, rows: rows)
        markManual()
        return true
    }

    // MARK: Live editing (stretch and drag, neighbours make room)

    /// The layout when the current drag began; every step is resolved from it.
    private var editStart: [WidgetInstance]?
    private var editID: UUID?
    /// The widget being dragged or stretched right now, if any.
    var editingWidget: UUID? { editID }
    /// The layout before the last finished drag, for ⌘Z.
    private var undoSnapshot: [WidgetInstance]?
    /// The layout right after that drag, in that style on that grid: ⌘Z only
    /// applies while nothing else has changed since.
    private var undoAfter: (widgets: [WidgetInstance], style: String, columns: Int, rows: Int)?

    func beginEdit(_ id: UUID) {
        editStart = widgets
        editID = id
    }

    /// Puts the dragged widget at `target`, pushing neighbours. False (and the last
    /// good layout stays) when it's smaller than the minimum or nothing fits.
    @discardableResult
    func updateEdit(to target: CellRect) -> Bool {
        guard let start = editStart, let id = editID,
              target.w >= WidgetSize.minimum.w, target.h >= WidgetSize.minimum.h,
              let result = LayoutPush.resolve(start, moving: id, to: target, columns: columns, rows: rows)
        else { return false }
        if result != widgets { widgets = result }
        return true
    }

    /// Finishes the drag: anchors follow the new places, a stretched widget keeps
    /// its new size from now on, and the layout is now the user's.
    func endEdit() {
        guard let start = editStart else { return }
        let id = editID
        editStart = nil
        editID = nil
        guard widgets != start else { return }
        undoSnapshot = start
        var settled = widgets
        for i in settled.indices { settled[i].reanchor(columns: columns, rows: rows) }
        if let i = settled.firstIndex(where: { $0.id == id }),
           settled[i].size != start.first(where: { $0.id == id })?.size {
            settled[i].sizeLocked = true
        }
        widgets = settled
        markManual()
        undoAfter = (widgets, activeStyleID, columns, rows)
    }

    /// The Size menu: the widget takes `size` where it is, pushing neighbours like a
    /// stretch, or moves to the first free spot; either way the size is locked.
    func setSize(_ id: UUID, to size: WidgetSize) {
        guard let w = widgets.first(where: { $0.id == id }) else { return }
        beginEdit(id)
        let target = CellRect(col: min(w.col, max(0, columns - size.w)), row: min(w.row, max(0, rows - size.h)),
                              w: size.w, h: size.h)
        let pushed = updateEdit(to: target)
        endEdit()
        if !pushed { resize(id, to: size) }
        if let i = widgets.firstIndex(where: { $0.id == id }), widgets[i].size == size, !widgets[i].sizeLocked {
            widgets[i].sizeLocked = true
            scheduleSave()
        }
    }

    /// Puts back the layout from before the last drag.
    func undoLastEdit() {
        guard let snapshot = undoSnapshot, let after = undoAfter else { return }
        undoSnapshot = nil
        undoAfter = nil
        // Anything since (another style, an added widget, a new screen) makes the snapshot stale.
        guard editStart == nil, after.style == activeStyleID, after.columns == columns, after.rows == rows,
              after.widgets == widgets else { return }
        widgets = snapshot
        markManual()
    }

    /// Resizes in place, or moves to the first spot with room.
    @discardableResult
    func resize(_ id: UUID, to size: WidgetSize) -> Bool {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return false }
        let inPlace = CellRect(col: widgets[i].col, row: widgets[i].row, w: size.w, h: size.h)
        if HomeGrid.fits(inPlace, columns: columns, rows: rows),
           HomeGrid.isFree(inPlace, among: widgets, ignoring: id) {
            widgets[i].size = size
            widgets[i].reanchor(columns: columns, rows: rows)
            markManual()
            return true
        }
        let others = widgets.filter { $0.id != id }
        guard let slot = HomeGrid.firstFreeSlot(for: size, among: others, columns: columns, rows: rows) else { return false }
        widgets[i].size = size
        (widgets[i].col, widgets[i].row) = slot
        widgets[i].reanchor(columns: columns, rows: rows)
        markManual()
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
        guard let data = try? JSONEncoder().encode(HomeFile(layouts: layouts, version: Self.fileVersion,
                                                            autoComposed: composeOnce ? nil : autoComposed.sorted())) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
