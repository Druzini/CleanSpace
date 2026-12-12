import Foundation
import Testing
@testable import CleanSpace

struct ColorEngineTests {
    static let palettes: [[String]] = [
        ["#070914", "#AA4E49"], ["#DBDCCE", "#91A092", "#2C1F17"], ["#F0F0F0", "#FAFAFA", "#E0E0E0"],
        ["#000000", "#181818", "#2A2A2A"], ["#4DBEDE", "#294D30", "#1BB4D7"], ["#FFF27A", "#FFE000"],
    ]

    @Test(arguments: palettes)
    func accentIsReadableOnBothSurfaces(palette: [String]) {
        for dark in [true, false] {
            let d = ColorEngine.derive(palette: palette, luminance: 0.4, topLuminance: 0.4, widgetsDark: dark, warmth: nil)
            let surface: SIMD3<Double> = dark ? SIMD3(repeating: 0.13) : SIMD3(repeating: 0.96)
            #expect(ColorEngine.contrast(d.accent, surface) >= 3, "\(palette) on \(dark ? "dark" : "light")")
        }
    }

    @Test func greyPhotoGetsAHueFromItsWarmth() {
        let grey = ["#808080", "#7A7A7A", "#909090"]
        let warm = ColorEngine.derive(palette: grey, luminance: 0.5, topLuminance: 0.5, widgetsDark: false, warmth: 0.4)
        let cool = ColorEngine.derive(palette: grey, luminance: 0.5, topLuminance: 0.5, widgetsDark: false, warmth: -0.4)
        #expect(warm.accent.x > warm.accent.z)
        #expect(cool.accent.z > cool.accent.x)
    }

    @Test func builtInScenesKeepTheirOwnAccent() {
        let style = StylePresets.all.first { $0.id == "media" }!
        #expect(style.derivedColors == nil)
        #expect(style.accent.hexString == style.accentHex)
    }

    @Test func headlineFollowsTheTopOfTheWallpaper() {
        let d = ColorEngine.derive(palette: ["#FFFFFF", "#202020"], luminance: 0.3, topLuminance: 0.8, widgetsDark: true, warmth: nil)
        #expect(!d.isLight && d.topIsLight)
    }

    @Test func thePhotoSetsTheColorsUnlessPickedByHand_andDimmingDarkensIt() throws {
        let cells = Array(repeating: 0.0, count: PhotoAnalysis.columns * PhotoAnalysis.rows)
        let photo = PhotoAnalysis(luminance: 0.9, topLuminance: 0.9, palette: ["#F4F4F4", "#B23A48"], colorfulness: 0.4,
                                  warmth: 0.5, interest: cells, subjects: [], mood: [.bright])
        let path = "/color-engine-test.jpg"
        PhotoAnalysisIndex.shared.replace([path: photo])
        defer { PhotoAnalysisIndex.shared.replace([:]) }
        var style = StylePresets.all.first { $0.id == "minimal" }!
        style.customWallpaperPath = path
        let derived = try #require(style.derivedColors)
        #expect(derived.isLight)
        #expect(style.accent.hexString == derived.accent.hex)
        style.dim = 0.5
        #expect(style.derivedColors?.isLight == false)
        style.manualAccent = true
        #expect(style.accent.hexString == style.accentHex)
    }
}
