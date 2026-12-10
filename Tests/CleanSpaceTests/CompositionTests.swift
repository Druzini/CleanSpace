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
}
