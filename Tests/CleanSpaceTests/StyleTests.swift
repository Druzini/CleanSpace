import Foundation
import SwiftUI
import Testing
@testable import CleanSpace

struct StylePresetTests {
    @Test(arguments: [(14, 7), (12, 6), (18, 9), (8, 5)])
    func presetLayoutsFitAndDontOverlap(columns: Int, rows: Int) {
        for style in StylePresets.all {
            let layout = StylePresets.layout(for: style.id, columns: columns, rows: rows)
            #expect(!layout.isEmpty, "\(style.id) has widgets")
            for (i, a) in layout.enumerated() {
                #expect(HomeGrid.fits(a.rect, columns: columns, rows: rows), "\(style.id) \(a.kind) fits")
                for b in layout[(i + 1)...] {
                    #expect(!a.rect.intersects(b.rect), "\(style.id): \(a.kind) overlaps \(b.kind)")
                }
            }
        }
    }

    @Test func minimalMatchesTheReferenceLook() {
        let minimal = StylePresets.all.first { $0.id == "minimal" }!
        #expect(minimal.dockShape == .edge)
        #expect(minimal.headline == .weekday)
        #expect(minimal.look == .frost)
        let layout = StylePresets.layout(for: "minimal", columns: 14, rows: 7)
        // Widgets hug the bottom corners, leaving the middle of the screen clear.
        #expect(layout.allSatisfy { $0.col + $0.size.w <= 4 || $0.col >= 10 })
        #expect(layout.allSatisfy { $0.row >= 3 })
    }

    @Test func focusBlocksMessagingApps() {
        let focus = StylePresets.all.first { $0.id == "focus" }!
        #expect(focus.blockedApps.contains("net.whatsapp.WhatsApp"))
        #expect(focus.dockShape == .autoHide)
    }
}

@MainActor
struct StyleStoreTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    }

    @Test func builtInsAlwaysExistAndCustomOnesCanBeDeleted() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = StyleStore(fileURL: file)
        #expect(StylePresets.all.allSatisfy { p in store.styles.contains { $0.id == p.id } })

        let copy = store.duplicate("gaming")!
        #expect(store.style(copy)?.isBuiltIn == false)
        store.delete(copy)
        #expect(store.style(copy) == nil)
        store.delete("gaming")                       // built-ins can't be deleted
        #expect(store.style("gaming") != nil)
    }

    @Test func homeKeepsASeparateLayoutPerStyle() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = HomeStore(fileURL: file)
        home.updateGrid(columns: 14, rows: 7)
        home.activate(styleID: "work")
        home.widgets = [WidgetInstance(kind: .notes, col: 0, row: 0, size: .small)]
        home.activate(styleID: "gaming")
        #expect(home.widgets.contains { $0.kind == .games })
        home.activate(styleID: "work")
        #expect(home.widgets.count == 1 && home.widgets[0].kind == .notes)
    }

    @Test func legacySingleLayoutBecomesWorkStyle() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let legacy = [WidgetInstance(kind: .todo, col: 1, row: 1, size: .tall)]
        try JSONEncoder().encode(legacy).write(to: file)
        let home = HomeStore(fileURL: file)
        #expect(home.layout(for: "work").first?.kind == .todo)
    }
}

struct ColorHexTests {
    @Test func roundTrip() {
        #expect(Color(hex: "#00E5FF")?.hexString == "#00E5FF")
        #expect(Color(hex: "nope") == nil)
    }
}

@MainActor
struct StyleTransitionTests {
    private func preset(_ id: String) -> Style { StylePresets.all.first { $0.id == id }! }

    @Test func eachPairGetsItsOwnKindOfMove() {
        #expect(StyleTransition.between(preset("work"), preset("media")) == .throughBlack)
        #expect(StyleTransition.between(preset("work"), preset("focus")) == .zoomIn)
        #expect(StyleTransition.between(preset("focus"), preset("gaming")) == .zoomOut)
        #expect(StyleTransition.between(preset("work"), preset("gaming")) == .slide)
        #expect(StyleTransition.between(preset("work"), preset("work")) == .none)
        #expect(StyleTransition.between(nil, preset("work")) == .none)
    }

    @Test func previewShowsAStyleWithoutSwitching() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = StyleStore(fileURL: file)
        store.setActive("work")
        store.preview("media")
        #expect(store.activeID == "work")
        #expect(store.shownID == "media")
        #expect(store.transition == .throughBlack)

        // Choosing the previewed style lands without a second animation.
        store.prepareTransition(to: "media", animated: true)
        #expect(store.transition == .none)
        store.setActive("media")
        #expect(store.shownID == "media")

        // Previewing the active style is the same as no preview.
        store.preview("media")
        #expect(store.shownID == "media" && store.transition == .none)
    }
}
