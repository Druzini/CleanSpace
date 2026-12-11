import Foundation
import Testing
@testable import CleanSpace

/// The grid's step halved (92 → 46 pt). Layouts saved by the old build must land
/// on exactly the same points.
@MainActor
struct FineGridTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("finegrid-\(UUID().uuidString).json")
    }

    /// A home.json as the old (big-cell) build wrote it: every built-in style's
    /// layout on a grid of `columns`×`rows` old cells, version 2.
    private func writeV2HomeFile(to url: URL, screen: CGSize) throws {
        var layouts: [String: [[String: Any]]] = [:]
        for style in StylePresets.all {
            let old = legacyMetrics(screen: screen, style: style)
            let fine = StylePresets.layout(for: style.id, columns: old.columns * 2, rows: old.rows * 2)
            layouts[style.id] = try fine.map { w in
                let data = try JSONEncoder().encode(w.scaledDown)
                return try JSONSerialization.jsonObject(with: data) as! [String: Any]
            }
        }
        let json: [String: Any] = ["layouts": layouts, "version": 2]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    /// The old build's grid: stride 92, same zones.
    private func legacyMetrics(screen: CGSize, style: Style) -> (origin: CGPoint, columns: Int, rows: Int) {
        let zones = HomeGridMetrics.zones(size: screen, style: style)
        let columns = max(4, Int((screen.width - 80 + 16) / 92))
        let rows = max(4, Int((screen.height - zones.gridTop - zones.bottom + 16) / 92))
        let used = CGFloat(columns) * 92 - 16
        return (CGPoint(x: ((screen.width - used) / 2).rounded(), y: zones.gridTop), columns, rows)
    }

    /// Where the old build drew `old` (in old cells): its anchor maths, stride 92.
    private func legacyFrame(of old: WidgetInstance, screen: CGSize, style: Style) -> CGRect {
        let m = legacyMetrics(screen: screen, style: style)
        func position(_ a: AxisAnchor, _ offset: Int, _ length: Int, _ count: Int) -> Int {
            let p = switch a {
            case .start: offset
            case .end: count - length - offset
            case .center: (count - length) / 2 + offset
            }
            return min(max(0, p), max(0, count - length))
        }
        let col = position(old.anchorX, old.offsetX, old.size.w, m.columns)
        let row = position(old.anchorY, old.offsetY, old.size.h, m.rows)
        return CGRect(x: m.origin.x + CGFloat(col) * 92, y: m.origin.y + CGFloat(row) * 92,
                      width: CGFloat(old.size.w) * 92 - 16, height: CGFloat(old.size.h) * 92 - 16)
    }

    @Test(arguments: [CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117), CGSize(width: 2560, height: 1440)])
    func finerGridKeepsEveryWidgetWhereItWas(screen: CGSize) throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        try writeV2HomeFile(to: file, screen: screen)
        let home = HomeStore(fileURL: file)
        home.styleLookup = { id in StylePresets.all.first { $0.id == id } }
        home.updateScreen(screen)
        for style in StylePresets.all {
            home.activate(styleID: style.id)
            let fine = HomeGridMetrics(size: screen, style: style)
            #expect(!home.widgets.isEmpty, "\(style.id)")
            for w in home.widgets {
                #expect(fine.frame(w.rect) == legacyFrame(of: w.scaledDown, screen: screen, style: style),
                        "\(style.id) \(w.kind) at \(screen)")
            }
        }
    }

    @Test func gridCountsAreEvenAndStepIs46() {
        let m = HomeGridMetrics(size: CGSize(width: 1728, height: 1117))
        #expect(m.columns % 2 == 0 && m.rows % 2 == 0)
        #expect(HomeGridMetrics.stride == 46)
        #expect(WidgetSize.small == WidgetSize(w: 4, h: 4))
        #expect(WidgetSize.small.design == WidgetSize(w: 2, h: 2))
    }

    @Test func v1FileStillLoads() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        try #"[{"kind":"clock","col":0,"row":0,"size":{"w":2,"h":2}}]"#.write(to: file, atomically: true, encoding: .utf8)
        let home = HomeStore(fileURL: file)
        home.updateScreen(CGSize(width: 1728, height: 1117))
        home.activate(styleID: "work")
        #expect(!home.widgets.isEmpty)
        #expect(home.widgets.allSatisfy { $0.size.w >= 4 && $0.size.h >= 4 })
    }
}

extension WidgetInstance {
    /// Back to the old big cells (test helper; the inverse of `scaled(by: 2)`).
    var scaledDown: WidgetInstance {
        var w = self
        w.col /= 2; w.row /= 2
        w.size = WidgetSize(w: size.w / 2, h: size.h / 2)
        w.offsetX /= 2; w.offsetY /= 2
        return w
    }
}
