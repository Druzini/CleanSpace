import Foundation
import Testing
@testable import CleanSpace

struct GradientWallpaperTests {
    let g = GradientWallpaper(colors: ["#101830", "#F0E0C0", "#C06040", "#406080"], seed: 3)

    @Test func sameSeedSameLook_otherSeedDiffers() {
        #expect(g.meshColors == g.meshColors)
        #expect(g.meshPoints() == g.meshPoints())
        var other = g
        other.seed = 4
        #expect(other.meshPoints() != g.meshPoints())
    }

    @Test func lightOnTopDarkBelow() {
        let rows = stride(from: 0, to: 9, by: 3).map { r in
            g.meshColors[r..<(r + 3)].map(GradientWallpaper.luminance).reduce(0, +) / 3
        }
        #expect(rows[0] > rows[1] && rows[1] > rows[2])
    }

    @Test func meshCoversTheScreen() {
        for phase in [0.0, 1.3, 7.9] {
            let p = g.meshPoints(phase: phase)
            #expect(p.count == 9)
            // Corners stay put; edge points stay on their edge.
            #expect(p[0] == SIMD2(0, 0) && p[2] == SIMD2(1, 0) && p[6] == SIMD2(0, 1) && p[8] == SIMD2(1, 1))
            #expect(p[1].y == 0 && p[7].y == 1 && p[3].x == 0 && p[5].x == 1)
            #expect(p.allSatisfy { $0.x >= -0.01 && $0.x <= 1.01 && $0.y >= -0.01 && $0.y <= 1.01 })
        }
    }

    @Test func oldStylesWithoutGradientStillLoad() throws {
        var style = StylePresets.all[0]
        let data = try JSONEncoder().encode(style)
        var dict = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        dict.removeValue(forKey: "gradient")
        let decoded = try JSONDecoder().decode(Style.self, from: JSONSerialization.data(withJSONObject: dict))
        #expect(decoded.gradient == nil)
        style.gradient = g
        let round = try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(style))
        #expect(round.gradient == g)
    }
}
