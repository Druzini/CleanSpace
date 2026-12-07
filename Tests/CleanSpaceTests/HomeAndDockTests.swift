import Foundation
import Testing
@testable import CleanSpace

struct HomeGridTests {
    private func widget(_ col: Int, _ row: Int, _ size: WidgetSize = .small) -> WidgetInstance {
        WidgetInstance(kind: .notes, col: col, row: row, size: size)
    }

    @Test func overlapDetection() {
        let a = CellRect(col: 0, row: 0, w: 2, h: 2)
        #expect(a.intersects(CellRect(col: 1, row: 1, w: 2, h: 2)))
        #expect(!a.intersects(CellRect(col: 2, row: 0, w: 2, h: 2)))   // touching edges is fine
    }

    @Test func firstFreeSlotSkipsOccupiedCells() {
        let taken = [widget(0, 0, .medium)]
        let slot = HomeGrid.firstFreeSlot(for: .small, among: taken, columns: 8, rows: 4)
        #expect(slot?.col == 4 && slot?.row == 0)
    }

    @Test func noSlotWhenGridIsFull() {
        let taken = [widget(0, 0, .large)]
        #expect(HomeGrid.firstFreeSlot(for: .small, among: taken, columns: 4, rows: 4) == nil)
    }

    @Test func normalizeMovesWidgetsOffASmallerScreen() {
        let widgets = [widget(0, 0), widget(12, 0)]   // second one was on a wide display
        let result = HomeGrid.normalized(widgets, columns: 8, rows: 4)
        #expect(result[0].col == 0)
        #expect(result.allSatisfy { HomeGrid.fits($0.rect, columns: 8, rows: 4) })
        #expect(!result[0].rect.intersects(result[1].rect))
    }

    @Test @MainActor func storeMoveRejectsCollisions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HomeStore(fileURL: file)
        store.widgets = [widget(0, 0), widget(2, 0)]
        let first = store.widgets[0].id
        #expect(!store.move(first, col: 2, row: 0))   // occupied
        #expect(store.move(first, col: 0, row: 2))
        #expect(store.widgets[0].row == 2)
    }

    @Test @MainActor func resizeFallsBackToAFreeSpot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HomeStore(fileURL: file)
        store.widgets = [widget(0, 0), widget(2, 0)]
        let first = store.widgets[0].id
        #expect(store.resize(first, to: .medium))     // can't grow in place → moves
        let resized = store.widgets.first { $0.id == first }!
        #expect(resized.size == .medium)
        #expect(!resized.rect.intersects(store.widgets[1].rect))
    }
}

struct DockOrderingTests {
    @Test func insertMovesExistingAndAppendsNew() {
        let list = ["/A.app", "/B.app", "/C.app"]
        #expect(DockOrdering.insert(["/C.app"], before: "/A.app", into: list) == ["/C.app", "/A.app", "/B.app"])
        #expect(DockOrdering.insert(["/D.app/"], before: nil, into: list) == ["/A.app", "/B.app", "/C.app", "/D.app"])
    }

    @Test func parsesSystemDockTiles() {
        let tiles: [[String: Any]] = [
            ["tile-data": ["file-data": ["_CFURLString": "file:///Applications/Safari.app/", "_CFURLStringType": 15]]],
            ["tile-data": ["file-label": "broken"]],
            ["tile-data": ["file-data": ["_CFURLString": "file:///System/Applications/Mail.app/"]]],
        ]
        #expect(DockOrdering.parseSystemDock(tiles) == ["/Applications/Safari.app", "/System/Applications/Mail.app"])
    }
}

struct MiscTests {
    @Test func weatherCodes() {
        #expect(WeatherCode.describe(0).symbol == "sun.max.fill")
        #expect(WeatherCode.describe(63).text == "Rain")
        #expect(WeatherCode.describe(96).symbol == "cloud.bolt.rain.fill")
    }

    @Test func appCategoryNames() {
        #expect(AppCatalog.categoryName("public.app-category.developer-tools") == "Developer Tools")
        #expect(AppCatalog.categoryName("public.app-category.puzzle-games") == "Games")
    }

    @Test func greetings() {
        #expect(ClockWidget.greeting(hour: 8) == "Good morning")
        #expect(ClockWidget.greeting(hour: 23) == "Good night")
    }
}
