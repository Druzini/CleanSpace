import Foundation
import Testing
@testable import CleanSpace

/// Screens CleanSpace must look right on: 13" default, 14"/16" defaults and "more space", external 1440p/4K-scaled.
let screens: [CGSize] = [
    CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900), CGSize(width: 1512, height: 982),
    CGSize(width: 1728, height: 1117), CGSize(width: 1800, height: 1169), CGSize(width: 2560, height: 1440),
]

@MainActor
struct LayoutLintTests {
    /// Every preset on every screen: inside the grid zone (so clear of the
    /// headline and the Dock), on screen, and not overlapping.
    @Test(arguments: screens)
    func presetsStayInTheirZone(screen: CGSize) {
        for style in StylePresets.all {
            let m = HomeGridMetrics(size: screen, style: style)
            let layout = StylePresets.layout(for: style.id, columns: m.columns, rows: m.rows)
            #expect(!layout.isEmpty, "\(style.id) @ \(screen)")
            let zones = HomeGridMetrics.zones(size: screen, style: style)
            let headlineBottom = zones.headlineTop + HomeGridMetrics.headlineHeight(style.headline)
            for (i, a) in layout.enumerated() {
                let f = m.frame(a.rect)
                #expect(f.minX >= 0 && f.maxX <= screen.width, "\(style.id) \(a.kind) on screen @ \(screen)")
                #expect(f.maxY <= screen.height - zones.bottom + 1, "\(style.id) \(a.kind) clear of Dock @ \(screen)")
                if style.headline != .none {
                    #expect(f.minY >= headlineBottom, "\(style.id) \(a.kind) below headline @ \(screen)")
                }
                for b in layout[(i + 1)...] {
                    #expect(!a.rect.intersects(b.rect), "\(style.id): \(a.kind) overlaps \(b.kind) @ \(screen)")
                }
            }
        }
    }

    /// Minimal keeps the reference shape everywhere: two clusters hugging the bottom corners.
    @Test(arguments: screens)
    func minimalHugsTheBottomCorners(screen: CGSize) {
        let style = StylePresets.all.first { $0.id == "minimal" }!
        let m = HomeGridMetrics(size: screen, style: style)
        let layout = StylePresets.layout(for: "minimal", columns: m.columns, rows: m.rows)
        #expect(layout.count == 6)
        #expect(layout.allSatisfy { $0.col + $0.size.w <= 8 || $0.col >= m.columns - 8 })
        #expect(layout.map { $0.row + $0.size.h }.max() == m.rows)
    }

    /// Focus is one centered row with no gaps.
    @Test(arguments: screens)
    func focusRowIsCenteredAndTight(screen: CGSize) {
        let style = StylePresets.all.first { $0.id == "focus" }!
        let m = HomeGridMetrics(size: screen, style: style)
        let layout = StylePresets.layout(for: "focus", columns: m.columns, rows: m.rows).sorted { $0.col < $1.col }
        for (a, b) in zip(layout, layout.dropFirst()) {
            #expect(a.col + a.size.w == b.col, "\(a.kind) touches \(b.kind) @ \(screen)")
        }
        let left = layout.first!.col
        let right = m.columns - (layout.last!.col + layout.last!.size.w)
        #expect(abs(left - right) <= 6)
    }
}

struct AnchorTests {
    @Test func anchoredWidgetKeepsItsCorner() {
        var w = WidgetInstance(kind: .clock, size: .small, x: .end, 0, y: .end, 0)
        w.resolve(columns: 28, rows: 14)
        #expect((w.col, w.row) == (24, 10))
        w.resolve(columns: 54, rows: 26)
        #expect((w.col, w.row) == (50, 22))
    }

    @Test func reanchorPicksTheNearestThird() {
        var w = WidgetInstance(kind: .notes, col: 22, row: 0, size: .small)
        w.reanchor(columns: 28, rows: 14)
        #expect(w.anchorX == .end && w.offsetX == 2)
        #expect(w.anchorY == .start && w.offsetY == 0)
        w.resolve(columns: 40, rows: 18)
        #expect((w.col, w.row) == (34, 0))
    }

    @Test func legacyWidgetsDecodeAsTopLeft() throws {
        let json = #"{"id":"\#(UUID())","kind":"todo","col":3,"row":2,"size":{"w":2,"h":4},"config":{}}"#
        let w = try JSONDecoder().decode(WidgetInstance.self, from: Data(json.utf8))
        #expect(w.anchorX == .start && w.offsetX == 3)
        #expect(w.anchorY == .start && w.offsetY == 2)
    }
}

@MainActor
struct HomeStoreGridTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    }

    /// The original bug: a window reports a tiny size before its real one, and
    /// the preset was placed on that bogus grid.
    @Test func tinySizesAreIgnored() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = HomeStore(fileURL: file)
        home.activate(styleID: "minimal")
        home.updateScreen(.zero)
        home.updateScreen(CGSize(width: 10, height: 10))
        #expect(home.widgets.isEmpty)
        home.updateScreen(CGSize(width: 1728, height: 1117))
        #expect(home.widgets.count == 6)
        #expect(home.widgets.allSatisfy { $0.row >= 2 })
    }

    @Test func layoutFollowsTheScreenSize() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = HomeStore(fileURL: file)
        home.activate(styleID: "minimal")
        home.updateScreen(CGSize(width: 1440, height: 900))
        let small = home.widgets.first { $0.kind == .weather }!
        home.updateScreen(CGSize(width: 2560, height: 1440))
        let big = home.widgets.first { $0.kind == .weather }!
        #expect(big.col + big.size.w == home.columns)
        #expect(big.col > small.col)
    }

    @Test func version1PresetsAreRepairedAndKeepSettings() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        // What the bug saved: Minimal squeezed into the top-left, with a note the user typed.
        let broken: [WidgetInstance] = [
            WidgetInstance(kind: .calendar, col: 0, row: 0, size: .medium),
            WidgetInstance(kind: .system, col: 0, row: 2, size: .small),
            WidgetInstance(kind: .clock, col: 2, row: 2, size: .small),
            WidgetInstance(kind: .notes, col: 4, row: 0, size: .medium, config: ["text": "buy milk"]),
            WidgetInstance(kind: .nowPlaying, col: 8, row: 0, size: .small),
            WidgetInstance(kind: .weather, col: 10, row: 0, size: .small),
        ]
        let custom = [WidgetInstance(kind: .inbox, col: 0, row: 0, size: .large)]
        struct V1: Encodable { var layouts: [String: [WidgetInstance]] }
        try JSONEncoder().encode(V1(layouts: ["minimal": broken, "gaming": custom])).write(to: file)

        let home = HomeStore(fileURL: file)
        home.activate(styleID: "minimal")
        home.updateScreen(CGSize(width: 1728, height: 1117))
        #expect(home.widgets.first { $0.kind == .notes }?.string("text") == "buy milk")
        #expect(home.widgets.first { $0.kind == .weather }.map { $0.col + $0.size.w } == home.columns)
        // A layout the user changed is left alone.
        #expect(home.layout(for: "gaming").map(\.kind) == [.inbox])
    }
}
