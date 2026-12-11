import CoreGraphics
import Foundation

/// How a photo fills the screen: scaled to cover it, centred, the overflow cut off.
struct PhotoCrop {
    private let shownW: CGFloat, shownH: CGFloat, cutX: CGFloat, cutY: CGFloat

    init(photoAspect: Double, screen: CGSize) {
        let screenAspect = screen.width / max(screen.height, 1)
        shownW = photoAspect > screenAspect ? screen.height * photoAspect : screen.width
        shownH = photoAspect > screenAspect ? screen.height : screen.width / max(photoAspect, 0.01)
        cutX = (shownW - screen.width) / 2
        cutY = (shownH - screen.height) / 2
    }

    /// The part of the photo behind `screenRect`, in 0…1 photo coordinates (top-left origin).
    func photoRect(for screenRect: CGRect) -> CGRect {
        let a = CGPoint(x: (screenRect.minX + cutX) / shownW, y: (screenRect.minY + cutY) / shownH)
        let b = CGPoint(x: (screenRect.maxX + cutX) / shownW, y: (screenRect.maxY + cutY) / shownH)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    /// Analysis grid cells (inclusive ranges) that a photo rect covers.
    static func cells(_ r: CGRect) -> (cols: ClosedRange<Int>, rows: ClosedRange<Int>) {
        let pc = PhotoAnalysis.columns, pr = PhotoAnalysis.rows
        let c0 = max(0, min(pc - 1, Int(r.minX * Double(pc)))), c1 = max(0, min(pc - 1, Int(r.maxX * Double(pc))))
        let r0 = max(0, min(pr - 1, Int(r.minY * Double(pr)))), r1 = max(0, min(pr - 1, Int(r.maxY * Double(pr))))
        return (c0...max(c0, c1), r0...max(r0, r1))
    }
}

/// The photo's dark masses, light and subjects behind each cell of the home grid.
/// Widgets belong on mass; light and subjects stay open.
struct WallpaperMap: Equatable {
    let columns: Int
    let rows: Int
    var mass: [Double]
    var light: [Double]
    var subject: [Bool]
    /// Brightness of the strip above the grid, per grid column (for the headline).
    var topBrightness: [Double]

    /// Mean mass under the rect.
    func mass(_ r: CellRect) -> Double {
        var sum = 0.0
        for row in r.row..<(r.row + r.h) { for col in r.col..<(r.col + r.w) { sum += mass[row * columns + col] } }
        return r.w * r.h > 0 ? sum / Double(r.w * r.h) : 0
    }

    func maxLight(_ r: CellRect) -> Double {
        var peak = 0.0
        for row in r.row..<(r.row + r.h) { for col in r.col..<(r.col + r.w) { peak = max(peak, light[row * columns + col]) } }
        return peak
    }

    func touchesSubject(_ r: CellRect) -> Bool {
        for row in r.row..<(r.row + r.h) { for col in r.col..<(r.col + r.w) where subject[row * columns + col] { return true } }
        return false
    }

    /// Where the headline belongs, 0…1 across the grid: over the brightest open
    /// stretch of the strip above the grid, at least 8 columns (4 old cells) wide and not above
    /// a widget. Nil when that strip is evenly lit (keep it centred).
    func headlineCenter(avoiding widgets: [CellRect]) -> Double? {
        guard let hi = topBrightness.max(), let lo = topBrightness.min(), hi - lo >= 0.1 else { return nil }
        let blocked = Set(widgets.flatMap { $0.col..<($0.col + $0.w) })
        let window = 8   // 4 old cells
        var best: (start: Int, mean: Double)?
        for start in 0...max(0, columns - window) where !(start..<(start + window)).contains(where: blocked.contains) {
            let mean = (start..<(start + window)).map { topBrightness[$0] }.reduce(0, +) / Double(window)
            if best == nil || mean > best!.mean { best = (start, mean) }
        }
        guard let best else { return nil }
        // Grow over neighbours that are about as bright, so the headline centres on the whole stretch.
        var lo2 = best.start, hi2 = best.start + window - 1
        while lo2 > 0, !blocked.contains(lo2 - 1), topBrightness[lo2 - 1] >= best.mean - 0.1 { lo2 -= 1 }
        while hi2 < columns - 1, !blocked.contains(hi2 + 1), topBrightness[hi2 + 1] >= best.mean - 0.1 { hi2 += 1 }
        return (Double(lo2) + Double(hi2 - lo2 + 1) / 2) / Double(columns)
    }

    static func from(_ a: PhotoAnalysis, screen: CGSize, metrics: HomeGridMetrics) -> WallpaperMap {
        let crop = PhotoCrop(photoAspect: a.aspect ?? Double(screen.width / max(screen.height, 1)), screen: screen)
        let subjects = a.subjects.filter { $0.width * $0.height < 0.25 }
        var map = WallpaperMap(columns: metrics.columns, rows: metrics.rows,
                               mass: Array(repeating: 0, count: metrics.columns * metrics.rows),
                               light: Array(repeating: 0, count: metrics.columns * metrics.rows),
                               subject: Array(repeating: false, count: metrics.columns * metrics.rows),
                               topBrightness: Array(repeating: 0, count: metrics.columns))
        for row in 0..<metrics.rows {
            for col in 0..<metrics.columns {
                // The cell plus half the gap around it, as BusyMap does.
                let f = metrics.frame(CellRect(col: col, row: row, w: 1, h: 1))
                    .insetBy(dx: -HomeGridMetrics.gap / 2, dy: -HomeGridMetrics.gap / 2)
                let area = crop.photoRect(for: f)
                let (pc, pr) = PhotoCrop.cells(area)
                var m = 0.0, l = 0.0, n = 0.0
                for r in pr { for c in pc { m += a.mass(column: c, row: r); l = max(l, a.light(column: c, row: r)); n += 1 } }
                let i = row * metrics.columns + col
                map.mass[i] = m / max(n, 1)
                map.light[i] = l
                map.subject[i] = subjects.contains { $0.intersects(area) }
            }
        }
        // The strip above the grid (at least the top fifth of the screen).
        let stripBottom = max(metrics.origin.y, screen.height * 0.2)
        for col in 0..<metrics.columns {
            let f = metrics.frame(CellRect(col: col, row: 0, w: 1, h: 1))
            let area = crop.photoRect(for: CGRect(x: f.minX, y: 0, width: f.width, height: stripBottom))
            let (pc, pr) = PhotoCrop.cells(area)
            var sum = 0.0, n = 0.0
            for r in pr { for c in pc { sum += a.brightness?[r * PhotoAnalysis.columns + c] ?? 0; n += 1 } }
            map.topBrightness[col] = sum / max(n, 1)
        }
        return map
    }

    /// A map drawn by hand, for tests.
    static func synthetic(columns: Int, rows: Int, mass: (Int, Int) -> Double, light: (Int, Int) -> Double,
                          subject: (Int, Int) -> Bool = { _, _ in false },
                          topBrightness: ((Int) -> Double)? = nil) -> WallpaperMap {
        func grid<T>(_ f: (Int, Int) -> T) -> [T] { (0..<rows).flatMap { r in (0..<columns).map { c in f(c, r) } } }
        return WallpaperMap(columns: columns, rows: rows, mass: grid(mass), light: grid(light), subject: grid(subject),
                            topBrightness: (0..<columns).map { topBrightness?($0) ?? 0.5 })
    }
}
