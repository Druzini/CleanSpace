import Foundation
import Testing
@testable import CleanSpace

struct LayoutPushTests {
    static func w(_ col: Int, _ row: Int, _ width: Int, _ height: Int, _ kind: WidgetKind = .notes) -> WidgetInstance {
        WidgetInstance(kind: kind, col: col, row: row, size: WidgetSize(w: width, h: height))
    }

    static func noOverlaps(_ ws: [WidgetInstance]) -> Bool {
        ws.allSatisfy { a in HomeGrid.isFree(a.rect, among: ws, ignoring: a.id) }
    }

    @Test func growingRightPushesTheNeighbourRight() throws {
        let a = Self.w(0, 0, 8, 4), b = Self.w(8, 0, 8, 4)
        let r = try #require(LayoutPush.resolve([a, b], moving: a.id, to: CellRect(col: 0, row: 0, w: 12, h: 4), columns: 36, rows: 20))
        #expect(r.first { $0.id == a.id }!.rect == CellRect(col: 0, row: 0, w: 12, h: 4))
        #expect(r.first { $0.id == b.id }!.rect == CellRect(col: 12, row: 0, w: 8, h: 4))
    }

    @Test func growingDownPushesTheNeighbourDown() throws {
        let a = Self.w(0, 0, 8, 4), b = Self.w(0, 4, 8, 4)
        let r = try #require(LayoutPush.resolve([a, b], moving: a.id, to: CellRect(col: 0, row: 0, w: 8, h: 6), columns: 36, rows: 20))
        #expect(r.first { $0.id == b.id }!.rect == CellRect(col: 0, row: 6, w: 8, h: 4))
    }

    @Test func shrinkingBackRestoresNeighbours() throws {
        let a = Self.w(0, 0, 8, 4), b = Self.w(8, 0, 8, 4)
        _ = try #require(LayoutPush.resolve([a, b], moving: a.id, to: CellRect(col: 0, row: 0, w: 12, h: 4), columns: 36, rows: 20))
        // Each step starts from the snapshot, so going back gives the snapshot.
        #expect(LayoutPush.resolve([a, b], moving: a.id, to: a.rect, columns: 36, rows: 20) == [a, b])
    }

    @Test func pushChainsAndNeverOverlaps() throws {
        let row = [Self.w(0, 0, 8, 4), Self.w(8, 0, 8, 4), Self.w(16, 0, 8, 4), Self.w(24, 0, 8, 4)]
        let r = try #require(LayoutPush.resolve(row, moving: row[0].id, to: CellRect(col: 0, row: 0, w: 12, h: 4), columns: 36, rows: 20))
        #expect(r.count == 4)
        #expect(Set(r.map(\.id)) == Set(row.map(\.id)))
        #expect(Self.noOverlaps(r))
        #expect(r.allSatisfy { HomeGrid.fits($0.rect, columns: 36, rows: 20) })
        #expect(r.first { $0.id == row[3].id }!.rect == CellRect(col: 28, row: 0, w: 8, h: 4))
    }

    @Test func noRoomReturnsNil() {
        let full = [Self.w(0, 0, 4, 4), Self.w(4, 0, 4, 4), Self.w(0, 4, 4, 4), Self.w(4, 4, 4, 4)]
        #expect(LayoutPush.resolve(full, moving: full[0].id, to: CellRect(col: 0, row: 0, w: 8, h: 4), columns: 8, rows: 8) == nil)
    }

    @Test func targetOutsideTheGridIsRefused() {
        let a = Self.w(0, 0, 8, 4)
        #expect(LayoutPush.resolve([a], moving: a.id, to: CellRect(col: 32, row: 0, w: 8, h: 4), columns: 36, rows: 20) == nil)
    }

    @Test func draggingAWidgetOntoAnotherPushesItAside() throws {
        let a = Self.w(0, 0, 4, 4), b = Self.w(8, 0, 4, 4)
        let r = try #require(LayoutPush.resolve([a, b], moving: a.id, to: CellRect(col: 6, row: 0, w: 4, h: 4), columns: 36, rows: 20))
        #expect(Self.noOverlaps(r))
        #expect(r.first { $0.id == a.id }!.rect == CellRect(col: 6, row: 0, w: 4, h: 4))
    }

    @Test func pushStepIsFast() {
        var ws: [WidgetInstance] = []
        for i in 0..<20 { ws.append(Self.w((i % 5) * 7, (i / 5) * 5, 6, 4)) }
        var rng = SystemRandomNumberGenerator()
        let clock = ContinuousClock()
        let t = clock.measure {
            for _ in 0..<200 {
                let w = Int.random(in: 4...14, using: &rng), h = Int.random(in: 4...10, using: &rng)
                _ = LayoutPush.resolve(ws, moving: ws[0].id, to: CellRect(col: 0, row: 0, w: w, h: h), columns: 36, rows: 20)
            }
        }
        #if DEBUG
        #expect(t / 200 < .milliseconds(20))
        #else
        #expect(t / 200 < .milliseconds(4))
        #endif
    }
}

@MainActor
struct EditSessionTests {
    private func store() -> (HomeStore, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("edit-\(UUID()).json")
        let home = HomeStore(fileURL: file)
        home.updateScreen(CGSize(width: 1728, height: 1117))
        home.activate(styleID: "work")
        return (home, file)
    }

    @Test func stretchAndUndo() throws {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        let before = home.widgets
        let first = try #require(home.widgets.first)
        home.beginEdit(first.id)
        #expect(home.updateEdit(to: CellRect(col: first.col, row: first.row, w: first.size.w + 2, h: first.size.h + 2)))
        home.endEdit()
        #expect(home.widgets.first { $0.id == first.id }!.size == WidgetSize(w: first.size.w + 2, h: first.size.h + 2))
        #expect(LayoutPushTests.noOverlaps(home.widgets))
        home.undoLastEdit()
        #expect(home.widgets == before)
    }

    @Test func tooSmallIsRefused() throws {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try #require(home.widgets.first)
        home.beginEdit(first.id)
        #expect(!home.updateEdit(to: CellRect(col: first.col, row: first.row, w: 3, h: 3)))
        home.endEdit()
        #expect(home.widgets.first { $0.id == first.id }!.size == first.size)
    }

    @Test func oddSizeSurvivesAScreenChange() throws {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        let count = home.widgets.count
        let first = try #require(home.widgets.first)
        home.beginEdit(first.id)
        #expect(home.updateEdit(to: CellRect(col: first.col, row: first.row, w: 5, h: 7)))
        home.endEdit()
        home.updateScreen(CGSize(width: 1280, height: 800))
        #expect(home.widgets.count == count)
        #expect(LayoutPushTests.noOverlaps(home.widgets))
        #expect(home.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: home.columns, rows: home.rows) })
    }
}

@MainActor
struct EditSafetyTests {
    private func store() -> (HomeStore, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID()).json")
        let home = HomeStore(fileURL: file)
        home.updateScreen(CGSize(width: 1728, height: 1117))
        home.activate(styleID: "work")
        return (home, file)
    }

    private func stretchFirst(_ home: HomeStore) {
        let w = home.widgets[0]
        home.beginEdit(w.id)
        _ = home.updateEdit(to: CellRect(col: w.col, row: w.row, w: w.size.w + 2, h: w.size.h))
        home.endEdit()
    }

    @Test func undoAfterASwitchLeavesTheOtherStyleAlone() {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        stretchFirst(home)
        home.activate(styleID: "minimal")
        let minimal = home.widgets
        home.undoLastEdit()
        #expect(home.widgets == minimal)
    }

    @Test func undoAfterAddingKeepsTheNewWidget() {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        stretchFirst(home)
        #expect(home.add(.pomodoro))
        let count = home.widgets.count
        home.undoLastEdit()
        #expect(home.widgets.count == count)
    }

    @Test func leavingEditModeClosesAnOpenDrag() {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        home.isEditing = true
        let w = home.widgets[0]
        home.beginEdit(w.id)
        _ = home.updateEdit(to: CellRect(col: w.col, row: w.row, w: w.size.w + 2, h: w.size.h))
        home.isEditing = false
        #expect(home.editingWidget == nil)
        #expect(home.widgets.first { $0.id == w.id }!.sizeLocked)
    }

    @Test func smallerDisplayNeverOverlaps() {
        let (home, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        for id in home.widgets.prefix(2).map(\.id) {
            home.setSize(id, to: WidgetSize(w: 13, h: 9))
        }
        let count = home.widgets.count
        home.updateScreen(CGSize(width: 1100, height: 760))
        #expect(home.widgets.count == count)
        #expect(LayoutPushTests.noOverlaps(home.widgets), "\(home.widgets.map { "\($0.kind) \($0.rect)" })")
        #expect(home.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: home.columns, rows: home.rows) })
    }
}
