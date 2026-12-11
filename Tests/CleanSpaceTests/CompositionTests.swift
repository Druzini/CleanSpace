import CoreGraphics
import Foundation
import Testing
@testable import CleanSpace

/// Builds analyses with chosen masses, light and subjects, for layout tests.
enum TestPhotos {
    static func analysis(mass: (Int, Int) -> Double, light: (Int, Int) -> Double,
                         subjects: [CGRect] = [], aspect: Double = 1.6) -> PhotoAnalysis {
        let cols = PhotoAnalysis.columns, rows = PhotoAnalysis.rows
        func grid(_ f: (Int, Int) -> Double) -> [Double] { (0..<rows).flatMap { r in (0..<cols).map { c in f(c, r) } } }
        return PhotoAnalysis(luminance: 0.4, topLuminance: 0.5, palette: ["#000000"], colorfulness: 0.2, warmth: 0,
                             interest: grid { _, _ in 0 }, subjects: subjects, mood: [.dark], aspect: aspect,
                             brightness: grid { c, r in 0.5 + light(c, r) * 0.5 - mass(c, r) * 0.4 },
                             mass: grid(mass), light: grid(light), horizon: nil)
    }
}

struct CompositionTests {
    @Test func mapFollowsTheCropAndCellsSampleTheirPartOfThePhoto() {
        // Mass only in photo columns 0–3; a 2:1 photo on a 1.6:1 screen loses 10% on each side.
        let a = TestPhotos.analysis(mass: { c, _ in c <= 3 ? 1 : 0 }, light: { _, _ in 0 }, aspect: 2.0)
        let screen = CGSize(width: 1600, height: 1000)
        let metrics = HomeGridMetrics(size: screen)
        let map = WallpaperMap.from(a, screen: screen, metrics: metrics)
        #expect(map.columns == metrics.columns && map.rows == metrics.rows)
        #expect(map.mass(CellRect(col: 0, row: 4, w: 2, h: 2)) > 0.5)
        #expect(map.mass(CellRect(col: map.columns / 2, row: 4, w: 2, h: 2)) < 0.1)
        #expect(map.topBrightness.count == map.columns)
    }

    @Test func subjectAndLightAreSampled() {
        let moon = CGRect(x: 0.45, y: 0.3, width: 0.1, height: 0.15)
        let a = TestPhotos.analysis(mass: { _, _ in 0.5 }, light: { c, r in (7...8).contains(c) && (3...4).contains(r) ? 0.9 : 0 },
                                    subjects: [moon], aspect: 1.6)
        let screen = CGSize(width: 1600, height: 1000)
        let map = WallpaperMap.from(a, screen: screen, metrics: HomeGridMetrics(size: screen))
        let middle = CellRect(col: map.columns / 2 - 2, row: 4, w: 4, h: 4)
        #expect(map.touchesSubject(middle))
        #expect(map.maxLight(middle) > 0.8)
        #expect(!map.touchesSubject(CellRect(col: 0, row: 0, w: 4, h: 4)))
    }

    // MARK: - Composer

    static let workPlan = StylePresets.plan(for: "work")!
    /// An empty busy map of `c`×`r` old cells (2×2 fine cells each).
    static func empty(_ c: Int, _ r: Int) -> BusyMap { .empty(columns: c * 2, rows: r * 2) }

    static func forestMap(noise: Double = 0) -> WallpaperMap {
        WallpaperMap.inOldCells(columns: 18, rows: 8,
                               mass: { c, r in (c < 4 || c >= 14 ? 0.9 : 0.1) + (Double((c * 7 + r * 3) % 5) - 2) * noise / 2 },
                               light: { c, _ in (7...10).contains(c) ? 0.9 : 0 },
                               topBrightness: { (7...10).contains($0) ? 0.9 : 0.2 })
    }

    static func noOverlaps(_ ws: [WidgetInstance]) -> Bool {
        for (i, a) in ws.enumerated() { for b in ws[(i + 1)...] where a.rect.intersects(b.rect) { return false } }
        return true
    }

    @Test func forestGetsWings() throws {
        let map = Self.forestMap()
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(result.shape == .wings)
        #expect(result.widgets.allSatisfy { map.maxLight($0.rect) <= Composer.lightLimit })
        #expect(Self.noOverlaps(result.widgets))
    }

    @Test func mountainOnOneSideGetsAColumnOnThatSide() throws {
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { c, _ in c >= 12 ? 0.9 : 0.05 }, light: { _, _ in 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(result.shape == .column)
        #expect(result.widgets.allSatisfy { $0.col >= 24 })
    }

    @Test func darkLandUnderAGlowingHorizonGetsAShelf() throws {
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { _, r in r >= 5 ? 0.9 : 0.05 },
                                         light: { _, r in r == 3 ? 0.8 : 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(result.shape == .shelf)
        #expect(result.widgets.allSatisfy { $0.row >= 10 })
    }

    @Test func neverCoversTheMoon() throws {
        let moon: (Int, Int) -> Bool = { c, r in (8...9).contains(c) && (2...3).contains(r) }
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { c, r in moon(c, r) ? 0 : 0.6 },
                                         light: { c, r in (7...10).contains(c) && (1...4).contains(r) ? 0.9 : 0 },
                                         subject: moon)
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(!result.widgets.contains { map.touchesSubject($0.rect) })
    }

    @Test func similarPhotosGetTheSameShape() throws {
        let a = try #require(Composer.compose(Self.workPlan, map: Self.forestMap(), busy: Self.empty(18, 8)))
        let b = try #require(Composer.compose(Self.workPlan, map: Self.forestMap(noise: 0.03), busy: Self.empty(18, 8)))
        #expect(a.shape == b.shape && a.mirrored == b.mirrored)
    }

    @Test func allBrightHasNoComposition() {
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { _, _ in 0 }, light: { _, _ in 0.9 })
        #expect(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) == nil)
    }

    @Test func userWidgetsAreNeverDroppedOnASmallGrid() throws {
        let kinds: [WidgetKind] = [.clock, .weather, .calendar, .reminders, .notes, .system, .todo, .nowPlaying]
        let eight = kinds.enumerated().map { WidgetInstance(kind: $1, col: ($0 % 6) * 4, row: ($0 / 6) * 4, size: .small) }
        let map = WallpaperMap.inOldCells(columns: 12, rows: 6, mass: { c, _ in c < 3 ? 0.9 : 0.1 }, light: { _, _ in 0.1 })
        let result = try #require(Composer.compose(SmartLayout.plan(from: eight), map: map, busy: Self.empty(12, 6)))
        #expect(result.widgets.count == 8)
        #expect(Set(result.widgets.map(\.id)) == Set(eight.map(\.id)))
        #expect(Self.noOverlaps(result.widgets))
        #expect(result.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: 24, rows: 12) })
    }

    /// A widget the user stretched to 13×9 keeps that size, or the composition gives up.
    @Test func compositionKeepsALockedHugeWidget() {
        let map = WallpaperMap.inOldCells(columns: 18, rows: 10,
                                          mass: { c, _ in c < 4 || c >= 14 ? 0.9 : 0.1 },
                                          light: { c, _ in (7...10).contains(c) ? 0.9 : 0 })
        let id = UUID()
        var plan = Self.workPlan
        plan.append(PlannedWidget(kind: .mail, importance: .secondary, sizes: [WidgetSize(w: 13, h: 9)], id: id, locked: true))
        let busy = Self.empty(18, 10)
        var seen = 0
        for layout in [Composer.compose(plan, map: map, busy: busy)?.widgets, Composer.fallback(plan, map: map, busy: busy)] {
            guard let layout, let huge = layout.first(where: { $0.id == id }) else { continue }
            seen += 1
            #expect(huge.size == WidgetSize(w: 13, h: 9))
            #expect(huge.sizeLocked)
            #expect(Self.noOverlaps(layout))
        }
        #expect(seen > 0, "the locked widget was placed somewhere")
    }

    /// Widgets that don't fit the shape stay off strong light too, when there's room elsewhere.
    @Test func leftoversStayOffTheLight() throws {
        let map = WallpaperMap.synthetic(columns: 36, rows: 20,
                                         mass: { c, _ in c < 12 ? 0.9 : 0 },
                                         light: { c, _ in (8..<12).contains(c) ? 0.62 : 0 })
        let plan = (0..<9).map { i in
            PlannedWidget(kind: WidgetKind.allCases[i], importance: i == 0 ? .hero : .secondary, sizes: [.medium])
        }
        let layout = try #require(Composer.compose(plan, map: map, busy: .empty(columns: 36, rows: 20))).widgets
        #expect(layout.count == 9)
        for w in layout { #expect(map.maxLight(w.rect) <= Composer.lightLimit, "\(w.kind) at \(w.rect) sits on light") }
    }

    @Test func choosingIsFast() {
        let map = Self.forestMap()
        let clock = ContinuousClock()
        let t = clock.measure { for _ in 0..<20 { _ = Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) } }
        // The spec's 10 ms is for the app (a release build, ~1 ms measured); unoptimised debug code runs ~10× slower.
        #if DEBUG
        #expect(t / 20 < .milliseconds(80))   // the fine grid has 4× the cells
        #else
        #expect(t / 20 < .milliseconds(10))
        #endif
    }

    // MARK: - Headline

    @Test func headlineSitsOverTheLightPath() throws {
        let wings = [CellRect(col: 0, row: 0, w: 8, h: 16), CellRect(col: 28, row: 0, w: 8, h: 16)]
        let center = try #require(Self.forestMap().headlineCenter(avoiding: wings))
        #expect(abs(center - 0.5) < 0.08)
    }

    @Test func headlineMovesToTheBrightSideAwayFromAColumn() throws {
        // Bright sky on the left (columns 2–7), a column of widgets on the right.
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { _, _ in 0.5 }, light: { _, _ in 0 },
                                         topBrightness: { (2...7).contains($0) ? 0.9 : 0.3 })
        let center = try #require(map.headlineCenter(avoiding: [CellRect(col: 28, row: 0, w: 8, h: 16)]))
        #expect(center > 0.15 && center < 0.35)
    }

    @Test func evenSkyKeepsTheHeadlineCentred() {
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { _, _ in 0.5 }, light: { _, _ in 0 },
                                         topBrightness: { _ in 0.6 })
        #expect(map.headlineCenter(avoiding: []) == nil)
    }

    @Test func fallbackStaysOffTheLight() {
        // No mass anywhere (so no shape), a bright band down the middle.
        let map = WallpaperMap.inOldCells(columns: 18, rows: 8, mass: { _, _ in 0 },
                                         light: { c, _ in (5...12).contains(c) ? 0.9 : 0.1 })
        #expect(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) == nil)
        let placed = Composer.fallback(Self.workPlan, map: map, busy: Self.empty(18, 8))
        #expect(!placed.isEmpty)
        #expect(placed.allSatisfy { map.maxLight($0.rect) <= Composer.lightLimit })
    }

    @Test func forestWithOneDarkerSideStillGetsWings() throws {
        // Left trees darker than the right ones: wings still frame the light.
        let map = WallpaperMap.inOldCells(columns: 18, rows: 10, mass: { c, _ in c < 4 ? 0.6 : (c >= 14 ? 0.35 : 0.05) },
                                         light: { c, _ in (7...11).contains(c) ? 0.9 : 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 10)))
        #expect(result.shape == .wings)
    }
}

extension WallpaperMap {
    /// A synthetic map described in the old 92-pt cells: `columns`×`rows` old cells,
    /// each 2×2 fine cells, the closures still reading old-cell coordinates.
    static func inOldCells(columns: Int, rows: Int, mass: (Int, Int) -> Double, light: (Int, Int) -> Double,
                           subject: (Int, Int) -> Bool = { _, _ in false },
                           topBrightness: ((Int) -> Double)? = nil) -> WallpaperMap {
        synthetic(columns: columns * 2, rows: rows * 2,
                  mass: { c, r in mass(c / 2, r / 2) }, light: { c, r in light(c / 2, r / 2) },
                  subject: { c, r in subject(c / 2, r / 2) },
                  topBrightness: topBrightness.map { f in { c in f(c / 2) } })
    }
}
