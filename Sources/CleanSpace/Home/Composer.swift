import CoreGraphics
import Foundation

/// The designed shapes widgets can take on a photo. The order is the tie-break order.
enum CompositionShape: String, CaseIterable {
    /// Two stacks, one against each edge, framing the open middle.
    case wings
    /// One stack against the left or right edge.
    case column
    /// A tight block in a corner: the hero and the rest packed beside it.
    case cornerBlock
    /// One row of widgets at one height, resting on the land below a horizon.
    case shelf
}

struct Composition {
    var shape: CompositionShape
    /// The hero sits on the right (for wings: the right wing holds the hero).
    var mirrored: Bool
    var widgets: [WidgetInstance]
    var score: Double
}

/// Lays a widget plan out as one designed shape on the photo's dark masses,
/// keeping the light and the subject open (see the wallpaper composition spec).
enum Composer {
    /// No widget cell may sit on light brighter than this.
    static var lightLimit = 0.6
    /// Shapes whose widgets sit on less mass than this don't count as a composition.
    static var minimumMass = 0.2
    /// Score lost for each essential widget that didn't fit in the shape.
    static let leftoverPenalty = 0.15
    /// Grid cells per shape unit: the shapes are designed in the old 92-pt cells,
    /// and the grid has 2×2 fine cells in each.
    static let u = 2
    /// Wings win over a one-sided shape when both sides have real ground.
    static let wingsBonus = 0.2
    /// Scores this close count as a tie, settled by `CompositionShape` order.
    static let tie = 0.02

    private struct Candidate {
        var shape: CompositionShape
        var mirrored: Bool
        var placed: [(index: Int, rect: CellRect)]
        var score: Double
    }

    static func compose(_ plan: [PlannedWidget], map: WallpaperMap, busy: BusyMap) -> Composition? {
        guard !plan.isEmpty, map.columns == busy.columns, map.rows == busy.rows else { return nil }
        // Most important first, keeping the plan's order within a level.
        let order = plan.indices.sorted { (plan[$0].importance, $0) < (plan[$1].importance, $1) }
        var best: Candidate?
        for shape in CompositionShape.allCases {
            guard let c = bestPlacement(of: shape, plan: plan, order: order, map: map) else { continue }
            // Earlier shapes win ties.
            if best == nil || c.score > best!.score + tie { best = c }
        }
        guard let best else { return nil }

        var shaped: [WidgetInstance] = best.placed.map { i, r in
            let item = plan[i]
            var w = WidgetInstance(id: item.id ?? UUID(), kind: item.kind, col: r.col, row: r.row,
                                   size: WidgetSize(w: r.w, h: r.h), config: item.config)
            w.sizeLocked = item.locked
            w.reanchor(columns: map.columns, rows: map.rows)
            return w
        }
        let used = Set(best.placed.map(\.index))
        let rest = order.filter { !used.contains($0) }.map { plan[$0] }
        if !rest.isEmpty {
            shaped = SmartLayout.arrange(rest, busy: leftoverCost(map: map, busy: busy), around: shaped)
        }
        return Composition(shape: best.shape, mirrored: best.mirrored, widgets: shaped, score: best.score)
    }

    // MARK: - Placements

    private static func bestPlacement(of shape: CompositionShape, plan: [PlannedWidget], order: [Int],
                                      map: WallpaperMap) -> Candidate? {
        let cols = map.columns, rows = map.rows
        let heroWidths = sizes(for: plan[order[0]]).map(\.w).filter { $0 <= 4 * u }
        let width = heroWidths.max() ?? 4 * u
        var best: Candidate?
        func consider(_ placed: [(Int, CellRect)], mirrored: Bool) {
            guard let score = score(placed, shape: shape, plan: plan, map: map) else { return }
            if best == nil || score > best!.score + 1e-9 {
                best = Candidate(shape: shape, mirrored: mirrored, placed: placed, score: score)
            }
        }
        switch shape {
        case .column:
            for right in [false, true] {
                for start in Swift.stride(from: 0, to: rows, by: u) {
                    let region = CellRect(col: right ? cols - width : 0, row: start, w: width, h: rows - start)
                    consider(pack(order, plan: plan, into: region, fromRight: right, strip: true), mirrored: right)
                }
            }
        case .wings:
            guard cols >= width * 2 + 4 * u else { return nil }
            let leftMass = map.mass(CellRect(col: 0, row: 0, w: width, h: rows))
            let rightMass = map.mass(CellRect(col: cols - width, row: 0, w: width, h: rows))
            // Mirror only for a real difference, so near-symmetric photos don't flip.
            let heroRight = rightMass > leftMass + 0.05
            for start in Swift.stride(from: 0, to: rows, by: u) {
                let left = CellRect(col: 0, row: start, w: width, h: rows - start)
                let right = CellRect(col: cols - width, row: start, w: width, h: rows - start)
                consider(wings(order, plan: plan, left: left, right: right, heroRight: heroRight), mirrored: heroRight)
            }
        case .cornerBlock:
            let blockW = min(cols, width * 2), heroH = sizes(for: plan[order[0]]).filter { $0.w <= width }.map(\.h).max() ?? 2 * u
            let blockH = min(rows, max(heroH, 2 * u))
            for right in [false, true] {
                for bottom in [false, true] {
                    let region = CellRect(col: right ? cols - blockW : 0, row: bottom ? rows - blockH : 0, w: blockW, h: blockH)
                    consider(pack(order, plan: plan, into: region, fromRight: right, strip: false), mirrored: right)
                }
            }
        case .shelf:
            let items = shelfItems(order, plan: plan, maxWidth: cols)
            let total = items.reduce(0) { $0 + $1.size.w }
            guard total > 0, rows >= 2 * u, cols >= total else { return nil }
            for row in Swift.stride(from: 0, through: rows - 2 * u, by: u) {
                for start in Swift.stride(from: 0, through: cols - total, by: u) {
                    var x = start
                    let placed = items.map { item -> (Int, CellRect) in
                        defer { x += item.size.w }
                        return (item.index, CellRect(col: x, row: row, w: item.size.w, h: 2 * u))
                    }
                    consider(placed, mirrored: start + total / 2 > cols / 2)
                }
            }
        }
        return best
    }

    /// Two stacks: the hero in its wing, then each widget into the shorter wing.
    private static func wings(_ order: [Int], plan: [PlannedWidget], left: CellRect, right: CellRect,
                              heroRight: Bool) -> [(Int, CellRect)] {
        var placedL: [(Int, CellRect)] = [], placedR: [(Int, CellRect)] = []
        func height(_ p: [(Int, CellRect)], _ region: CellRect) -> Int { (p.map { $0.1.row + $0.1.h }.max() ?? region.row) - region.row }
        for (n, i) in order.enumerated() {
            let toRight = n == 0 ? heroRight : height(placedR, right) < height(placedL, left)
            let tries = toRight ? [(right, true), (left, false)] : [(left, false), (right, true)]
            for (region, isRight) in tries {
                let current = isRight ? placedR : placedL
                if let r = slot(for: plan[i], in: region, among: current.map(\.1), fromRight: isRight, strip: true) {
                    if isRight { placedR.append((i, r)) } else { placedL.append((i, r)) }
                    break
                }
            }
        }
        return placedL + placedR
    }

    /// First-fit packing into a region, from its top, from the outer edge.
    private static func pack(_ order: [Int], plan: [PlannedWidget], into region: CellRect, fromRight: Bool,
                             strip: Bool) -> [(Int, CellRect)] {
        var placed: [(Int, CellRect)] = []
        for i in order {
            if let r = slot(for: plan[i], in: region, among: placed.map(\.1), fromRight: fromRight, strip: strip) {
                placed.append((i, r))
            }
        }
        return placed
    }

    /// Where a widget goes in a region. In a strip it takes the strip's full width,
    /// or half of it (two sit side by side), so the stack has straight edges.
    private static func slot(for item: PlannedWidget, in region: CellRect, among taken: [CellRect],
                             fromRight: Bool, strip: Bool) -> CellRect? {
        var options = sizes(for: item).filter { $0.w <= region.w && $0.h <= region.h }
        if strip {
            let full = options.filter { $0.w == region.w }, half = options.filter { $0.w * 2 == region.w }
            options = full + half
        }
        for size in options {
            for row in region.row...(region.row + region.h - size.h) {
                let colsRange = Array(region.col...(region.col + region.w - size.w))
                for col in fromRight ? colsRange.reversed() : colsRange {
                    let r = CellRect(col: col, row: row, w: size.w, h: size.h)
                    if !taken.contains(where: { $0.intersects(r) }) { return r }
                }
            }
        }
        return nil
    }

    /// Widgets for a shelf: each at height 2, in order, while the row has room.
    private static func shelfItems(_ order: [Int], plan: [PlannedWidget], maxWidth: Int) -> [(index: Int, size: WidgetSize)] {
        var items: [(Int, WidgetSize)] = [], used = 0
        for i in order {
            guard let size = sizes(for: plan[i]).first(where: { $0.h == 2 * u && used + $0.w <= maxWidth }) else { continue }
            items.append((i, size))
            used += size.w
        }
        return items
    }

    /// The plan's own sizes first, then the other sizes the widget supports.
    private static func sizes(for item: PlannedWidget) -> [WidgetSize] {
        if item.locked, let size = item.sizes.first { return [size] }
        var seen = Set<WidgetSize>()
        return (item.sizes + item.kind.sizes).filter { seen.insert($0).inserted }
    }

    // MARK: - Scoring

    /// Mean mass under the shape, less a penalty when a one-sided shape sits on
    /// the photo's lighter side, less a penalty for each essential widget left
    /// out. Wings frame the photo, so instead of a side they need ground under
    /// both stacks: the weaker wing counts for half. Nil when a widget touches the
    /// subject or strong light.
    private static func score(_ placed: [(Int, CellRect)], shape: CompositionShape, plan: [PlannedWidget],
                              map: WallpaperMap) -> Double? {
        guard !placed.isEmpty else { return nil }
        let middle = Double(map.columns) / 2
        var massSum = 0.0, cells = 0.0, centroid = 0.0
        var sides = [(mass: 0.0, cells: 0.0), (mass: 0.0, cells: 0.0)]
        for (_, r) in placed {
            if map.touchesSubject(r) || map.maxLight(r) > lightLimit { return nil }
            let n = Double(r.w * r.h), m = map.mass(r) * n
            let x = Double(r.col) + Double(r.w) / 2
            massSum += m
            cells += n
            centroid += x * n
            let side = x < middle ? 0 : 1
            sides[side].mass += m
            sides[side].cells += n
        }
        var mean = massSum / cells
        guard mean >= minimumMass else { return nil }
        if shape == .wings {
            let means = sides.map { $0.cells > 0 ? $0.mass / $0.cells : 0 }
            let weaker = means.min() ?? 0, stronger = means.max() ?? 0
            // The look the user picked first: when both sides have real ground, frame the light.
            mean = weaker >= max(minimumMass, stronger / 2) ? mean + wingsBonus : (mean + weaker) / 2
        } else {
            let shapeSide = (centroid / cells / Double(map.columns) - 0.5) * 2
            // Only a shape clearly off centre can be on the wrong side.
            if abs(shapeSide) > 0.2 { mean -= 0.5 * max(0, -(shapeSide > 0 ? 1 : -1) * photoSide(map)) }
        }
        let placedIDs = Set(placed.map(\.0))
        let leftOut = plan.indices.filter { !placedIDs.contains($0) && plan[$0].importance != .optional }.count
        return mean - Double(leftOut) * leftoverPenalty
    }

    /// Which side the photo's mass leans to, −1 (left) … +1 (right).
    private static func photoSide(_ map: WallpaperMap) -> Double {
        let half = map.columns / 2
        let left = map.mass(CellRect(col: 0, row: 0, w: half, h: map.rows))
        let right = map.mass(CellRect(col: map.columns - half, row: 0, w: half, h: map.rows))
        return (right - left) / max(right + left, 0.001)
    }

    /// When no shape fits: the old engine, steered off the light and the subject.
    static func fallback(_ plan: [PlannedWidget], map: WallpaperMap, busy: BusyMap) -> [WidgetInstance] {
        SmartLayout.arrange(plan, busy: leftoverCost(map: map, busy: busy))
    }

    /// Where leftover widgets may go: calm, on mass, away from light and the subject.
    private static func leftoverCost(map: WallpaperMap, busy: BusyMap) -> BusyMap {
        var cost = busy
        for i in cost.cost.indices {
            // The subject and strong light are as off-limits for leftovers as for the shape;
            // when there's truly no room, light is the lesser evil.
            let open = map.subject[i] ? BusyMap.subject + 0.1 : map.light[i] > lightLimit ? BusyMap.subject + 0.05 : 0
            cost.cost[i] = min(1, max(cost.cost[i], map.light[i], open, (1 - map.mass[i]) * 0.6))
        }
        return cost
    }
}
