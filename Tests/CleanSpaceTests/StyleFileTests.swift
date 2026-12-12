import Foundation
import Testing
@testable import CleanSpace

struct StyleFileTests {
    private func file(_ change: (inout StyleFile) -> Void = { _ in }) -> StyleFile {
        var style = StylePresets.all[0]
        style.blockedApps = ["net.whatsapp.WhatsApp"]
        style.customWallpaperPath = "/Users/someone/Pictures/me.jpg"
        var f = StyleFile(style: style, widgets: [
            WidgetInstance(kind: .notes, col: 1, row: 2, size: .small, config: ["text": "the door code", "tint": "blue"]),
            WidgetInstance(kind: .weather, col: 9, row: 2, size: .medium, config: ["city": "Haifa", "units": "c"]),
            WidgetInstance(kind: .todo, col: 20, row: 2, size: .small, config: ["items": "call the bank", "title": "Secret plan"]),
        ], composed: true, dock: ["com.apple.Safari"], photo: Data([1, 2, 3]), photoName: "a-b-12345678901-unsplash.jpg")
        change(&f)
        return f
    }

    /// The file is meant for other people: nothing personal may be in its bytes.
    @Test func nothingPersonalLeavesTheMac() throws {
        let data = try file().encoded()
        for secret in ["the door code", "Haifa", "call the bank", "Secret plan", "someone", "whatsapp"] {
            #expect(data.range(of: Data(secret.utf8)) == nil, "\(secret)")
        }
        let back = try StyleFile.decode(data)
        #expect(back.widgets.map(\.config) == [["tint": "blue"], ["units": "c"], [:]])
        #expect(back.style.look == file().style.look && back.photo == Data([1, 2, 3]) && !back.style.isBuiltIn)
    }

    @Test func strangeFilesAreRefusedWithAReason() throws {
        #expect(throws: StyleFile.Failure.unreadable) { try StyleFile.decode(Data("hello".utf8)) }
        let newer = try file { $0.version = 99 }.encoded()
        #expect(throws: StyleFile.Failure.tooNew) { try StyleFile.decode(newer) }
    }

    /// A hand-made file can't crash the layout, write outside its folder or flood the screen.
    @Test func hostileValuesAreTamed() throws {
        let f = file {
            $0.photoName = "../../../Library/evil.jpg"
            $0.style.dim = .infinity
            $0.style.name = String(repeating: "x", count: 5000)
            $0.widgets = (0..<500).map { _ in WidgetInstance(kind: .clock, col: .max, row: .min, size: WidgetSize(w: .max, h: -5)) }
        }.cleaned
        #expect(f.photoName == "evil.jpg")
        #expect(f.style.dim == 0 && f.style.name.count == 40 && f.widgets.count == 40)
        #expect(Set(f.widgets.map(\.id)).count == 40)
        var w = f.widgets[0]
        w.resolve(columns: 36, rows: 16)
        #expect(w.col >= 0 && w.size.w <= 40 && w.size.h == WidgetSize.minimum.h)
    }
}

@MainActor
struct StarterPhotoTests {
    private let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Assets/Wallpapers")

    /// Every built-in style finds its own photo among the ones that ship.
    @Test func everyBuiltInStyleHasItsPhoto() throws {
        let ids = try FileManager.default.contentsOfDirectory(atPath: source.path).compactMap { PhotoLibrary.parseCredit($0).unsplashID }
        #expect(StylePresets.all.allSatisfy { ids.contains(StylePresets.photoID(for: $0.id) ?? "?") })
    }

    @Test func anEmptiedLibraryStaysEmpty() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("starter-\(UUID().uuidString)")
        let one = dir.appendingPathComponent("one")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: source.path).first { $0.hasSuffix(".jpg") })
        try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: one.appendingPathComponent(name))
        let library = PhotoLibrary(folder: dir.appendingPathComponent("lib"))
        await library.addStarterPhotos(from: one)
        #expect(library.photos.count == 1)
        library.remove(library.photos[0])
        let again = PhotoLibrary(folder: dir.appendingPathComponent("lib"))
        await again.addStarterPhotos(from: one)
        #expect(again.photos.isEmpty)
    }
}
