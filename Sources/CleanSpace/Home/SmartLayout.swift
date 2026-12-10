import CoreGraphics
import Foundation

// MARK: - What to place

/// How much a widget matters to a style. The hero is placed first and gets the
/// best spot; optional widgets are left out when there's no quiet place for them.
enum WidgetImportance: Int, Codable, Comparable {
    case hero, secondary, optional
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

struct PlannedWidget {
    var kind: WidgetKind
    var importance: WidgetImportance
    /// Sizes to try, preferred first.
    var sizes: [WidgetSize]
    var config: [String: String] = [:]
    /// Keeps an existing widget's identity (and so its state) when re-arranging.
    var id: UUID? = nil
}

// MARK: - Where it's quiet

/// How busy the wallpaper is behind each grid cell, 0 (calm) … 1 (the subject).
struct BusyMap: Equatable {
    let columns: Int
    let rows: Int
    var cost: [Double]

    static func empty(columns: Int, rows: Int) -> BusyMap {
        BusyMap(columns: columns, rows: rows, cost: Array(repeating: 0, count: columns * rows))
    }

    subscript(col: Int, row: Int) -> Double { cost[row * columns + col] }

    func cost(of r: CellRect) -> (mean: Double, max: Double) {
        var total = 0.0, peak = 0.0
        for row in r.row..<(r.row + r.h) {
            for col in r.col..<(r.col + r.w) {
                let c = self[col, row]
                total += c
                peak = Swift.max(peak, c)
            }
        }
        return (total / Double(r.w * r.h), peak)
    }

    /// Cost the subject gets: never covered unless nothing else fits.
    static let subject = 0.8

    /// Maps a photo's analysis onto the home grid. The photo fills the screen
    /// and is cropped (like the wallpaper view), so each cell looks at the part
    /// of the photo that's actually behind it.
    static func from(_ analysis: PhotoAnalysis, photoAspect: Double, screen: CGSize, metrics: HomeGridMetrics) -> BusyMap {
        var map = BusyMap.empty(columns: metrics.columns, rows: metrics.rows)
        guard screen.width > 0, screen.height > 0, photoAspect > 0 else { return map }
        // Displayed photo size in screen points, and how much is cut off each side.
        let screenAspect = screen.width / screen.height
        let shownW = photoAspect > screenAspect ? screen.height * photoAspect : screen.width
        let shownH = photoAspect > screenAspect ? screen.height : screen.width / photoAspect
        let cutX = (shownW - screen.width) / 2, cutY = (shownH - screen.height) / 2
        func photoPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x + cutX) / shownW, y: (p.y + cutY) / shownH) }

        // Only distinct subjects count as "the subject": a box around half the photo is just "the view".
        let subjects = analysis.subjects.filter { $0.width * $0.height < 0.25 }
        let pc = PhotoAnalysis.columns, pr = PhotoAnalysis.rows
        for row in 0..<metrics.rows {
            for col in 0..<metrics.columns {
                // The cell plus half the gap around it: a widget's shadow and margin count too.
                let f = metrics.frame(CellRect(col: col, row: row, w: 1, h: 1))
                    .insetBy(dx: -HomeGridMetrics.gap / 2, dy: -HomeGridMetrics.gap / 2)
                let a = photoPoint(f.origin), b = photoPoint(CGPoint(x: f.maxX, y: f.maxY))
                let area = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
                let c0 = max(0, min(pc - 1, Int(a.x * Double(pc)))), c1 = max(0, min(pc - 1, Int(b.x * Double(pc))))
                let r0 = max(0, min(pr - 1, Int(a.y * Double(pr)))), r1 = max(0, min(pr - 1, Int(b.y * Double(pr))))
                var sum = 0.0, peak = 0.0, n = 0.0
                for r in r0...r1 { for c in c0...c1 {
                    let v = analysis.interest(column: c, row: r)
                    sum += v; peak = max(peak, v); n += 1
                } }
                // Mostly the average, nudged up by the busiest bit behind the cell.
                var value = 0.6 * (sum / n) + 0.4 * peak
                if subjects.contains(where: { $0.intersects(area) }) { value = max(value, subject) }
                map.cost[row * metrics.columns + col] = min(1, value)
            }
        }
        return map
    }
}

// MARK: - Placing

enum SmartLayout {
    /// Places `plan` on the grid, most important first, in the calmest spots,
    /// keeping widgets near the screen's edges and near each other.
    static func arrange(_ plan: [PlannedWidget], busy: BusyMap) -> [WidgetInstance] {
        let columns = busy.columns, rows = busy.rows
        var placed: [WidgetInstance] = []
        // Stable order: importance, then the plan's own order.
        let ordered = plan.enumerated().sorted { ($0.element.importance, $0.offset) < ($1.element.importance, $1.offset) }

        for (_, item) in ordered {
            var best: (rect: CellRect, score: Double, size: WidgetSize)?
            for (sizeRank, size) in item.sizes.enumerated() {
                guard size.w <= columns, size.h <= rows else { continue }
                for row in 0...(rows - size.h) {
                    for col in 0...(columns - size.w) {
                        let r = CellRect(col: col, row: row, w: size.w, h: size.h)
                        guard HomeGrid.isFree(r, among: placed) else { continue }
                        let cost = busy.cost(of: r)
                        if item.importance == .optional {
                            // Optional widgets only join a group on calm ground, never stand alone.
                            if cost.max >= 0.55 || cost.mean >= 0.35 { continue }
                            if !placed.contains(where: { distance(r, $0.rect) == 0 }) { continue }
                        }
                        let s = score(r, cost: cost, item: item, sizeRank: sizeRank, placed: placed, columns: columns, rows: rows)
                        if best == nil || s < best!.score { best = (r, s, size) }
                    }
                }
            }
            guard let best else { continue }
            var w = WidgetInstance(id: item.id ?? UUID(), kind: item.kind, col: best.rect.col, row: best.rect.row,
                                   size: best.size, config: item.config)
            w.reanchor(columns: columns, rows: rows)
            placed.append(w)
        }
        return placed
    }

    /// Lower is better.
    private static func score(_ r: CellRect, cost: (mean: Double, max: Double), item: PlannedWidget, sizeRank: Int,
                              placed: [WidgetInstance], columns: Int, rows: Int) -> Double {
        // 1. The wallpaper: calm is good; covering the subject is a last resort.
        var s = cost.mean * 2 + max(0, cost.max - 0.5) * 2
        if cost.max >= BusyMap.subject { s += 10 }
        // 2. A smaller size than wanted costs a little, so a calm big spot wins.
        s += Double(sizeRank) * 0.35
        // 3. Widgets live along the edges and in the corners, leaving the middle to the picture.
        let dx = Double(min(r.col, columns - r.col - r.w)) / Double(max(1, columns / 2))
        let dy = Double(min(r.row, rows - r.row - r.h)) / Double(max(1, rows / 2))
        // The hero anchors a group, so it wants a corner.
        s += min(dx, dy) * 0.6 + (dx + dy) * (item.importance == .hero ? 0.4 : 0.15)
        // 4. Others join a group: touching a neighbour is best, lined up with it even better.
        if item.importance != .hero, !placed.isEmpty {
            let gap = placed.map { distance(r, $0.rect) }.min() ?? 0
            s += gap == 0 ? -0.5 : Double(gap) * 0.35
            if placed.contains(where: { distance(r, $0.rect) == 0 && aligned(r, $0.rect) }) { s -= 0.2 }
            // A tidy block, not a staircase: empty cells left inside the group's outline cost.
            let group = placed.map(\.rect).filter { distance(r, $0) <= 1 }
            if !group.isEmpty {
                let before = bounds(group), after = bounds(group + [r])
                let used = group.reduce(0) { $0 + $1.w * $1.h } + r.w * r.h
                let holesBefore = before.w * before.h - group.reduce(0) { $0 + $1.w * $1.h }
                let holesAfter = after.w * after.h - used
                // Filling a hole is rewarded the same way.
                s += Double(holesAfter - holesBefore) * 0.06
            }
            // Stay near the hero, so the group grows around it instead of along a line.
            if let hero = placed.first {
                let dc = abs(Double(r.col) + Double(r.w) / 2 - Double(hero.col) - Double(hero.size.w) / 2)
                let dr = abs(Double(r.row) + Double(r.h) / 2 - Double(hero.row) - Double(hero.size.h) / 2)
                s += max(dc, dr * 1.4) * 0.07
            }
        }
        return s
    }

    /// Two touching rects share an edge line (tops, bottoms, lefts or rights line up).
    private static func aligned(_ a: CellRect, _ b: CellRect) -> Bool {
        a.row == b.row || a.row + a.h == b.row + b.h || a.col == b.col || a.col + a.w == b.col + b.w
    }

    private static func bounds(_ rects: [CellRect]) -> CellRect {
        let minC = rects.map(\.col).min()!, minR = rects.map(\.row).min()!
        let maxC = rects.map { $0.col + $0.w }.max()!, maxR = rects.map { $0.row + $0.h }.max()!
        return CellRect(col: minC, row: minR, w: maxC - minC, h: maxR - minR)
    }

    /// Empty cells between two rects (0 when they touch).
    private static func distance(_ a: CellRect, _ b: CellRect) -> Int {
        let gx = max(0, max(a.col - (b.col + b.w), b.col - (a.col + a.w)))
        let gy = max(0, max(a.row - (b.row + b.h), b.row - (a.row + a.h)))
        return max(gx, gy)
    }

    /// A plan from widgets already on screen: the biggest one is the hero, the rest
    /// secondary, and each may shrink to a smaller size the widget supports.
    static func plan(from widgets: [WidgetInstance]) -> [PlannedWidget] {
        let hero = widgets.max { $0.size.w * $0.size.h < $1.size.w * $1.size.h }?.id
        return widgets.map { w in
            let smaller = w.kind.sizes.filter { $0.w * $0.h < w.size.w * w.size.h }
                .sorted { $0.w * $0.h > $1.w * $1.h }
            return PlannedWidget(kind: w.kind, importance: w.id == hero ? .hero : .secondary,
                                 sizes: [w.size] + smaller, config: w.config, id: w.id)
        }
    }
}
