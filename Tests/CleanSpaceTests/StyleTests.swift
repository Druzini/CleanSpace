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
        let layout = StylePresets.layout(for: "minimal", columns: 28, rows: 14)
        // Widgets hug the bottom corners, leaving the middle of the screen clear.
        #expect(layout.allSatisfy { $0.col + $0.size.w <= 8 || $0.col >= 20 })
        #expect(layout.allSatisfy { $0.row >= 6 })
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

    // MARK: - Composing around the photo

    /// A home on a 1728×1117 screen whose Work style shows a photo.
    private func photoHome(_ file: URL) -> HomeStore {
        let home = HomeStore(fileURL: file)
        home.styleLookup = { id in
            guard var s = StylePresets.all.first(where: { $0.id == id }) else { return nil }
            s.customWallpaperPath = "/photos/forest.jpg"
            return s
        }
        home.updateScreen(CGSize(width: 1728, height: 1117))
        home.activate(styleID: "work")
        return home
    }

    /// Trees on both sides of the grid, light in the middle.
    private func forest(_ home: HomeStore) -> (Style) -> WallpaperMap? {
        { style in
            let g = home.grid(for: style.id)
            return WallpaperMap.synthetic(columns: g.columns, rows: g.rows,
                                          mass: { c, _ in c < 4 || c >= g.columns - 4 ? 0.9 : 0.1 },
                                          light: { c, _ in abs(Double(c) - Double(g.columns) / 2) < 2 ? 0.9 : 0 })
        }
    }

    // MARK: Sizes the user chose

    @Test func arrangeKeepsAStretchedSize() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        home.mapProvider = forest(home)
        let count = home.widgets.count
        let first = try #require(home.widgets.first)
        home.beginEdit(first.id)
        #expect(home.updateEdit(to: CellRect(col: first.col, row: first.row, w: 10, h: 6)))
        home.endEdit()
        #expect(home.widgets.first { $0.id == first.id }!.sizeLocked)
        home.arrangeAroundWallpaper()
        #expect(home.widgets.count == count)
        #expect(home.widgets.first { $0.id == first.id }?.size == WidgetSize(w: 10, h: 6))
    }

    @Test func smallerDisplayKeepsLockedWidgets() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = HomeStore(fileURL: file)
        var a = WidgetInstance(kind: .mail, col: 0, row: 0, size: WidgetSize(w: 16, h: 10)); a.sizeLocked = true
        var b = WidgetInstance(kind: .tasks, col: 16, row: 0, size: WidgetSize(w: 16, h: 10)); b.sizeLocked = true
        home.updateGrid(columns: 36, rows: 20)
        home.widgets = [a, b]
        home.updateGrid(columns: 20, rows: 12)
        #expect(Set(home.widgets.map(\.id)) == [a.id, b.id])
        #expect(LayoutPushTests.noOverlaps(home.widgets))
        #expect(home.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: 20, rows: 12) })
    }

    @Test func resetClearsLocks() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        let first = try #require(home.widgets.first)
        home.setSize(first.id, to: .large)
        #expect(home.widgets.contains { $0.sizeLocked })
        home.resetToPreset()
        #expect(!home.widgets.contains { $0.sizeLocked })
    }

    @Test func sizeMenuLocks() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        let first = try #require(home.widgets.first { $0.size != .large })
        home.setSize(first.id, to: .large)
        let after = try #require(home.widgets.first { $0.id == first.id })
        #expect(after.size == .large)
        #expect(after.sizeLocked)
    }

    @Test func lockedFlagIsOptionalInTheFile() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"clock","col":0,"row":0,"size":{"w":4,"h":4},"config":{},"anchorX":"start","anchorY":"start","offsetX":0,"offsetY":0}"#
        let w = try JSONDecoder().decode(WidgetInstance.self, from: Data(old.utf8))
        #expect(!w.sizeLocked)
    }

    @Test func choosingAPhotoComposesThatStyle() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        let before = home.widgets
        home.mapProvider = forest(home)
        #expect(home.compose(styleID: "work"))
        #expect(home.autoComposed.contains("work"))
        #expect(home.widgets.map(\.rect) != before.map(\.rect))
        #expect(Set(home.widgets.map(\.id)) == Set(before.map(\.id)))   // same widgets, rearranged
    }

    @Test func unanalysedPhotoWaitsThenComposes() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        home.mapProvider = { _ in nil }
        let before = home.widgets
        #expect(!home.compose(styleID: "work"))
        #expect(home.widgets == before && !home.autoComposed.contains("work"))
        home.mapProvider = forest(home)
        home.analysisArrived()
        #expect(home.autoComposed.contains("work"))
    }

    @Test func composeNeverDropsAWidgetOnAFullGrid() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        // Fill the grid with small notes until nothing more fits.
        while home.add(.notes) {}
        let before = Set(home.widgets.map(\.id))
        home.mapProvider = forest(home)
        home.compose(styleID: "work")
        #expect(Set(home.widgets.map(\.id)) == before)
        #expect(home.widgets.allSatisfy { HomeGrid.isFree($0.rect, among: home.widgets, ignoring: $0.id) })
    }

    @Test func manualEditWhileWaitingForTheAnalysisIsKept() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        home.mapProvider = { _ in nil }
        #expect(!home.compose(styleID: "work"))          // waiting for the analysis
        home.remove(try #require(home.widgets.first).id) // the user edits meanwhile
        let edited = home.widgets
        home.mapProvider = forest(home)
        home.analysisArrived()
        #expect(home.widgets == edited)
        #expect(!home.autoComposed.contains("work"))
    }

    @Test func photoChangesReportOnlyStylesWhosePhotoChanged() {
        var a = StylePresets.all[0], b = StylePresets.all[1]
        a.customWallpaperPath = "/p/one.jpg"
        var changes = PhotoChanges([a, b])
        #expect(changes.changed(in: [a, b]).isEmpty)
        b.customWallpaperPath = "/p/two.jpg"
        #expect(changes.changed(in: [a, b]) == [b.id])
        // A duplicated style arrives with a photo: that's not a photo change.
        var copy = a
        copy.id = "copy-of-a"
        #expect(changes.changed(in: [a, b, copy]).isEmpty)
        // Back to no photo: nothing to compose for.
        b.customWallpaperPath = nil
        #expect(changes.changed(in: [a, b, copy]).isEmpty)
    }

    @Test func layoutsSavedBeforeCompositionAreComposedOnce() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        photoHome(file).saveNow()
        // Strip the key, as a home.json written by an older build has none.
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["autoComposed"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let home = photoHome(file)
        home.mapProvider = forest(home)
        home.analysisArrived()
        #expect(home.autoComposed.contains("work"))
        home.saveNow()
        // Once only: the next launch keeps whatever the user does from here.
        let again = photoHome(file)
        again.mapProvider = forest(again)
        again.remove(try #require(again.widgets.first).id)
        let edited = again.widgets
        again.analysisArrived()
        #expect(again.widgets == edited)
    }

    @Test func aStyleWithoutAPhotoKeepsItsLayout() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = HomeStore(fileURL: file)   // presets: no photo
        home.updateScreen(CGSize(width: 1728, height: 1117))
        home.activate(styleID: "work")
        home.mapProvider = { _ in nil }
        let before = home.widgets
        #expect(!home.compose(styleID: "work"))
        home.mapProvider = forest(home)
        home.analysisArrived()   // nothing was waiting
        #expect(home.widgets == before && home.autoComposed.isEmpty)
    }

    @Test func manualEditStopsRecomposeOnScreenChange() throws {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        var calls = 0
        let provider = forest(home)
        home.mapProvider = { calls += 1; return provider($0) }
        home.compose(styleID: "work")
        let w = try #require(home.widgets.first)
        home.remove(w.id)
        #expect(!home.autoComposed.contains("work"))
        let callsBefore = calls
        home.updateScreen(CGSize(width: 1440, height: 900))
        #expect(calls == callsBefore)
    }

    @Test func composedLayoutRecomposesOnScreenChange() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        var calls = 0
        let provider = forest(home)
        home.mapProvider = { calls += 1; return provider($0) }
        home.compose(styleID: "work")
        let callsBefore = calls
        home.updateScreen(CGSize(width: 1440, height: 900))
        #expect(calls > callsBefore)
        #expect(home.autoComposed.contains("work"))
        #expect(home.widgets.allSatisfy { HomeGrid.fits($0.rect, columns: home.columns, rows: home.rows) })
    }

    @Test func autoComposedIsSaved() {
        let file = tempURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let home = photoHome(file)
        home.mapProvider = forest(home)
        home.compose(styleID: "work")
        home.saveNow()
        #expect(HomeStore(fileURL: file).autoComposed.contains("work"))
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

@MainActor
struct StyleEditorAccessTests {
    @Test func pencilOpensTheActiveStyleInTheEditor() {
        let router = SettingsRouter()
        router.openStyle("minimal")
        #expect(router.pane == .styles)
        #expect(router.styleID == "minimal")
    }
}

@MainActor
struct DockModeTests {
    private func store() -> StyleStore {
        StyleStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("styles-\(UUID().uuidString).json"))
    }

    @Test func onlyFocusHidesItsDock() {
        for style in StylePresets.all { #expect((style.dockShape == .autoHide) == (style.id == "focus"), "\(style.id)") }
    }

    /// The Dock used to look at its mode only when the *style* changed, so picking
    /// another Dock shape in Settings left it hidden (or stuck on screen).
    @Test func changingTheDockShapeOfTheStyleInUseIsAnnounced() {
        let styles = store()
        let id = styles.activeID
        let first: DockShape = styles.active.dockShape == .autoHide ? .edge : .autoHide
        var seen: [DockShape] = []
        let watch = styles.activeDockShape.sink { seen.append($0) }
        defer { watch.cancel() }
        styles.update(id) { $0.dockShape = first }
        styles.update(id) { $0.dockShape = .floating }
        styles.update(id) { $0.dim = 0.2 }   // not the Dock's business
        #expect(seen.suffix(2) == [first, .floating])
        #expect(seen.count == 3)
    }
}

@MainActor
struct DefaultPhotoTests {
    private func photo(_ id: String, unsplash: String? = nil) -> LibraryPhoto {
        LibraryPhoto(id: id, file: id + ".jpg", photographer: nil, unsplashID: unsplash,
                     pixelWidth: 100, pixelHeight: 60, importedAt: .now)
    }
    private func url(_ p: LibraryPhoto) -> String { "/library/" + p.file }

    @Test func stylesWithoutAPhotoGetOneFromTheLibrary() {
        var styles = StylePresets.all
        styles[0].customWallpaperPath = "/mine.jpg"
        let wanted = StylePresets.photoID(for: "focus")!
        let library = [photo("a"), photo("b", unsplash: wanted), photo("c")]
        let filled = StylePresets.withPhotos(styles, library: library, path: url, exists: { _ in true })
        #expect(filled[0].customWallpaperPath == "/mine.jpg")          // the user's choice stays
        #expect(filled.first { $0.id == "focus" }?.customWallpaperPath == "/library/b.jpg")
        #expect(filled.allSatisfy { $0.customWallpaperPath != nil })
        // The same answer every time.
        #expect(StylePresets.withPhotos(styles, library: library, path: url, exists: { _ in true }) == filled)
    }

    @Test func aDeletedPhotoIsReplaced_anEmptyLibraryChangesNothing() {
        var styles = StylePresets.all
        styles[0].customWallpaperPath = "/gone.jpg"
        let filled = StylePresets.withPhotos(styles, library: [photo("a")], path: url, exists: { $0 != "/gone.jpg" })
        #expect(filled[0].customWallpaperPath == "/library/a.jpg")
        #expect(StylePresets.withPhotos(styles, library: [], path: url, exists: { _ in false }) == styles)
    }
}
