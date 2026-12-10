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
        #expect(map.mass(CellRect(col: 0, row: 2, w: 1, h: 1)) > 0.5)
        #expect(map.mass(CellRect(col: map.columns / 2, row: 2, w: 1, h: 1)) < 0.1)
        #expect(map.topBrightness.count == map.columns)
    }

    @Test func subjectAndLightAreSampled() {
        let moon = CGRect(x: 0.45, y: 0.3, width: 0.1, height: 0.15)
        let a = TestPhotos.analysis(mass: { _, _ in 0.5 }, light: { c, r in (7...8).contains(c) && (3...4).contains(r) ? 0.9 : 0 },
                                    subjects: [moon], aspect: 1.6)
        let screen = CGSize(width: 1600, height: 1000)
        let map = WallpaperMap.from(a, screen: screen, metrics: HomeGridMetrics(size: screen))
        let middle = CellRect(col: map.columns / 2 - 1, row: 2, w: 2, h: 2)
        #expect(map.touchesSubject(middle))
        #expect(map.maxLight(middle) > 0.8)
        #expect(!map.touchesSubject(CellRect(col: 0, row: 0, w: 2, h: 2)))
    }

    // MARK: - Composer

    static let workPlan = StylePresets.plan(for: "work")!
    static func empty(_ c: Int, _ r: Int) -> BusyMap { .empty(columns: c, rows: r) }

    static func forestMap(noise: Double = 0) -> WallpaperMap {
        WallpaperMap.synthetic(columns: 18, rows: 8,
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
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { c, _ in c >= 12 ? 0.9 : 0.05 }, light: { _, _ in 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(result.shape == .column)
        #expect(result.widgets.allSatisfy { $0.col >= 12 })
    }

    @Test func darkLandUnderAGlowingHorizonGetsAShelf() throws {
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, r in r >= 5 ? 0.9 : 0.05 },
                                         light: { _, r in r == 3 ? 0.8 : 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)))
        #expect(result.shape == .shelf)
        #expect(result.widgets.allSatisfy { $0.row >= 5 })
    }

    @Test func neverCoversTheMoon() throws {
        let moon: (Int, Int) -> Bool = { c, r in (8...9).contains(c) && (2...3).contains(r) }
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { c, r in moon(c, r) ? 0 : 0.6 },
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
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, _ in 0 }, light: { _, _ in 0.9 })
        #expect(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) == nil)
    }

    @Test func userWidgetsAreNeverDroppedOnASmallGrid() throws {
        let kinds: [WidgetKind] = [.clock, .weather, .calendar, .reminders, .notes, .system, .todo, .nowPlaying]
        let eight = kinds.enumerated().map { WidgetInstance(kind: $1, col: ($0 % 6) * 2, row: ($0 / 6) * 2, size: .small) }
        let map = WallpaperMap.synthetic(columns: 12, rows: 6, mass: { c, _ in c < 3 ? 0.9 : 0.1 }, light: { _, _ in 0.1 })
        let result = try #require(Composer.compose(SmartLayout.plan(from: eight), map: map, busy: Self.empty(12, 6)))
        #expect(result.widgets.count == 8)
        #expect(Set(result.widgets.map(\.id)) == Set(eight.map(\.id)))
        #expect(Self.noOverlaps(result.widgets))
        #expect(result.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: 12, rows: 6) })
    }

    @Test func choosingIsFast() {
        let map = Self.forestMap()
        let clock = ContinuousClock()
        let t = clock.measure { for _ in 0..<20 { _ = Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) } }
        // The spec's 10 ms is for the app (a release build, ~1 ms measured); unoptimised debug code runs ~10× slower.
        #if DEBUG
        #expect(t / 20 < .milliseconds(40))
        #else
        #expect(t / 20 < .milliseconds(10))
        #endif
    }

    // MARK: - Headline

    @Test func headlineSitsOverTheLightPath() throws {
        let wings = [CellRect(col: 0, row: 0, w: 4, h: 8), CellRect(col: 14, row: 0, w: 4, h: 8)]
        let center = try #require(Self.forestMap().headlineCenter(avoiding: wings))
        #expect(abs(center - 0.5) < 0.08)
    }

    @Test func headlineMovesToTheBrightSideAwayFromAColumn() throws {
        // Bright sky on the left (columns 2–7), a column of widgets on the right.
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, _ in 0.5 }, light: { _, _ in 0 },
                                         topBrightness: { (2...7).contains($0) ? 0.9 : 0.3 })
        let center = try #require(map.headlineCenter(avoiding: [CellRect(col: 14, row: 0, w: 4, h: 8)]))
        #expect(center > 0.15 && center < 0.35)
    }

    @Test func evenSkyKeepsTheHeadlineCentred() {
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, _ in 0.5 }, light: { _, _ in 0 },
                                         topBrightness: { _ in 0.6 })
        #expect(map.headlineCenter(avoiding: []) == nil)
    }

    @Test func fallbackStaysOffTheLight() {
        // No mass anywhere (so no shape), a bright band down the middle.
        let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, _ in 0 },
                                         light: { c, _ in (5...12).contains(c) ? 0.9 : 0.1 })
        #expect(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 8)) == nil)
        let placed = Composer.fallback(Self.workPlan, map: map, busy: Self.empty(18, 8))
        #expect(!placed.isEmpty)
        #expect(placed.allSatisfy { map.maxLight($0.rect) <= Composer.lightLimit })
    }

    @Test func forestWithOneDarkerSideStillGetsWings() throws {
        // Left trees darker than the right ones: wings still frame the light.
        let map = WallpaperMap.synthetic(columns: 18, rows: 10, mass: { c, _ in c < 4 ? 0.6 : (c >= 14 ? 0.35 : 0.05) },
                                         light: { c, _ in (7...11).contains(c) ? 0.9 : 0.1 })
        let result = try #require(Composer.compose(Self.workPlan, map: map, busy: Self.empty(18, 10)))
        #expect(result.shape == .wings)
    }
}
