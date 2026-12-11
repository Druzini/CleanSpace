import CoreGraphics
import Foundation
import Testing
@testable import CleanSpace

struct SmartLayoutTests {
    static let grids = [(36, 16), (28, 14), (24, 12), (48, 22)]
    static let styles = ["minimal", "focus", "media", "gaming", "work"]

    /// A busy map with a subject block in the middle and a gentle texture elsewhere.
    static func subjectInMiddle(columns: Int, rows: Int) -> BusyMap {
        var map = BusyMap.empty(columns: columns, rows: rows)
        for r in 0..<rows { for c in 0..<columns {
            let inMiddle = abs(Double(c) - Double(columns) / 2) < Double(columns) / 6 && abs(Double(r) - Double(rows) / 2) < Double(rows) / 4
            map.cost[r * columns + c] = inMiddle ? 0.9 : Double((c * 7 + r * 3) % 5) * 0.05
        } }
        return map
    }

    @Test(arguments: grids)
    func everyStyleFitsWithoutOverlapsAndAvoidsTheSubject(columns: Int, rows: Int) throws {
        let busy = Self.subjectInMiddle(columns: columns, rows: rows)
        for id in Self.styles {
            let plan = try #require(StylePresets.plan(for: id))
            let layout = SmartLayout.arrange(plan, busy: busy)
            #expect(layout.contains { $0.kind == plan.first { $0.importance == .hero }!.kind }, "\(id): hero placed")
            for (i, a) in layout.enumerated() {
                #expect(HomeGrid.fits(a.rect, columns: columns, rows: rows), "\(id) \(a.kind) fits")
                #expect(busy.cost(of: a.rect).max < BusyMap.subject, "\(id) \(a.kind) avoids the subject on \(columns)x\(rows)")
                for b in layout[(i + 1)...] { #expect(!a.rect.intersects(b.rect), "\(id): \(a.kind) overlaps \(b.kind)") }
            }
        }
    }

    @Test func busyEverywhereStillPlacesTheEssentialsButDropsOptionals() throws {
        var busy = BusyMap.empty(columns: 36, rows: 16)
        busy.cost = busy.cost.map { _ in 0.7 }
        let plan = try #require(StylePresets.plan(for: "minimal"))
        let layout = SmartLayout.arrange(plan, busy: busy)
        let required = plan.filter { $0.importance != .optional }.map(\.kind)
        #expect(Set(layout.map(\.kind)) == Set(required))
    }

    @Test func optionalWidgetsJoinAGroup() throws {
        let plan = try #require(StylePresets.plan(for: "work"))
        let layout = SmartLayout.arrange(plan, busy: .empty(columns: 18, rows: 8))
        let optional = Set(plan.filter { $0.importance == .optional }.map(\.kind))
        for w in layout where optional.contains(w.kind) {
            let touches = layout.contains { o in
                o.id != w.id && !(w.col > o.col + o.size.w || o.col > w.col + w.size.w || w.row > o.row + o.size.h || o.row > w.row + w.size.h)
            }
            #expect(touches, "\(w.kind) sits alone")
        }
    }

    @Test func calmScreenGivesOneTidyGroup() throws {
        let plan = try #require(StylePresets.plan(for: "minimal"))
        let layout = SmartLayout.arrange(plan, busy: .empty(columns: 18, rows: 8))
        #expect(layout.count == plan.count)
        let minC = layout.map(\.col).min()!, maxC = layout.map { $0.col + $0.size.w }.max()!
        let minR = layout.map(\.row).min()!, maxR = layout.map { $0.row + $0.size.h }.max()!
        let used = layout.reduce(0) { $0 + $1.size.w * $1.size.h }
        // At most a quarter of the group's outline is empty.
        #expect(Double(used) / Double((maxC - minC) * (maxR - minR)) >= 0.75)
    }

    @Test func rearrangingKeepsWidgetsAndTheirSettings() {
        let widgets = [WidgetInstance(kind: .calendar, col: 0, row: 0, size: .large, config: ["days": "3"]),
                       WidgetInstance(kind: .notes, col: 4, row: 0, size: .medium, config: ["text": "hi"])]
        let plan = SmartLayout.plan(from: widgets)
        #expect(plan.first { $0.kind == .calendar }?.importance == .hero)
        let layout = SmartLayout.arrange(plan, busy: .empty(columns: 14, rows: 7))
        #expect(Set(layout.map(\.id)) == Set(widgets.map(\.id)))
        #expect(layout.first { $0.kind == .notes }?.config["text"] == "hi")
    }

    @Test func croppedPartOfThePhotoDoesNotCount() {
        // A very wide photo whose left fifth is busy: on a 16:10 screen that part is cut off.
        var interest = [Double](repeating: 0, count: PhotoAnalysis.columns * PhotoAnalysis.rows)
        for r in 0..<PhotoAnalysis.rows { for c in 0..<3 { interest[r * PhotoAnalysis.columns + c] = 1 } }
        let analysis = PhotoAnalysis(luminance: 0.5, topLuminance: 0.5, palette: [], colorfulness: 0, warmth: 0,
                                     interest: interest, subjects: [], mood: [], aspect: 3)
        let screen = CGSize(width: 1728, height: 1080)
        let metrics = HomeGridMetrics(size: screen)
        let wide = BusyMap.from(analysis, photoAspect: 3, screen: screen, metrics: metrics)
        #expect(wide.cost.max()! < 0.1)
        // The same photo at the screen's own shape shows the busy edge on the left.
        let fitted = BusyMap.from(analysis, photoAspect: 1728.0 / 1080, screen: screen, metrics: metrics)
        #expect(fitted[0, 3] > 0.8 && fitted[metrics.columns - 1, 3] < 0.1)
    }
}
