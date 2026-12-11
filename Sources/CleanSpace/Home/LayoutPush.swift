import Foundation

/// Moving or stretching one widget while its neighbours make room, like the
/// iPhone home screen. Pure: every drag step is resolved from the layout as it
/// was when the drag began, so dragging back puts the neighbours back.
enum LayoutPush {
    /// The layout with `id` at exactly `target` and every widget it (or a pushed
    /// neighbour) lands on moved as little as possible: first the way the drag is
    /// going, then the other ways. Nil when there's no overlap-free layout.
    static func resolve(_ start: [WidgetInstance], moving id: UUID, to target: CellRect,
                        columns: Int, rows: Int) -> [WidgetInstance]? {
        guard HomeGrid.fits(target, columns: columns, rows: rows),
              let mi = start.firstIndex(where: { $0.id == id }) else { return nil }
        var result = start
        let original = start[mi].rect
        result[mi].col = target.col
        result[mi].row = target.row
        result[mi].size = WidgetSize(w: target.w, h: target.h)

        let directions = preferred(from: original, to: target)
        var settled: [CellRect] = [target]
        var settledIDs: Set<UUID> = [id]
        var queue = overlapping(target, in: result, excluding: settledIDs)
        var budget = columns * rows

        while !queue.isEmpty {
            let i = queue.removeFirst()
            guard !settledIDs.contains(result[i].id) else { continue }
            let rect = result[i].rect
            if !settled.contains(where: { $0.intersects(rect) }) {
                continue   // something earlier moved away; it can stay where it is
            }
            budget -= 1
            guard budget > 0, let moved = place(rect, directions: directions, avoiding: settled,
                                                columns: columns, rows: rows) else { return nil }
            result[i].col = moved.col
            result[i].row = moved.row
            settled.append(moved)
            settledIDs.insert(result[i].id)
            for j in overlapping(moved, in: result, excluding: settledIDs) where !queue.contains(j) { queue.append(j) }
        }
        // Anything the pushes landed on that wasn't queued yet.
        let ok = result.allSatisfy { a in HomeGrid.isFree(a.rect, among: result, ignoring: a.id) }
        return ok ? result : nil
    }

    /// The nearest free spot for `rect`, one cell at a time, the drag's way first.
    private static func place(_ rect: CellRect, directions: [(Int, Int)], avoiding settled: [CellRect],
                              columns: Int, rows: Int) -> CellRect? {
        for step in 1...max(columns, rows) {
            for (dx, dy) in directions {
                let c = CellRect(col: rect.col + dx * step, row: rect.row + dy * step, w: rect.w, h: rect.h)
                if HomeGrid.fits(c, columns: columns, rows: rows), !settled.contains(where: { $0.intersects(c) }) {
                    return c
                }
            }
        }
        return nil
    }

    /// Indices of widgets overlapping `rect`, nearest first.
    private static func overlapping(_ rect: CellRect, in widgets: [WidgetInstance], excluding: Set<UUID>) -> [Int] {
        widgets.indices
            .filter { !excluding.contains(widgets[$0].id) && widgets[$0].rect.intersects(rect) }
            .sorted { distance(widgets[$0].rect, rect) < distance(widgets[$1].rect, rect) }
    }

    private static func distance(_ a: CellRect, _ b: CellRect) -> Int {
        abs((a.col * 2 + a.w) - (b.col * 2 + b.w)) + abs((a.row * 2 + a.h) - (b.row * 2 + b.h))
    }

    /// The four directions, the ones the drag is growing or travelling toward first.
    private static func preferred(from a: CellRect, to b: CellRect) -> [(Int, Int)] {
        var first: [(Int, Int)] = []
        if b.col + b.w > a.col + a.w || b.col > a.col { first.append((1, 0)) }
        if b.row + b.h > a.row + a.h || b.row > a.row { first.append((0, 1)) }
        if b.col < a.col { first.append((-1, 0)) }
        if b.row < a.row { first.append((0, -1)) }
        let all = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        return first + all.filter { d in !first.contains { $0 == d } }
    }
}
