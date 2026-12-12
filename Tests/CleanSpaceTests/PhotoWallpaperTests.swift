import AppKit
import SwiftUI
import Testing
@testable import CleanSpace

@MainActor
struct PhotoWallpaperTests {
    private func makePhoto() throws -> String {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1000, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString).png")
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        return url.path
    }

    private func wait(until done: () -> Bool) async {
        for _ in 0..<60 where !done() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The desktop settles on its size a moment after it first appears (and again when the
    /// display changes). The photo has to be loaded for the size that stays, or the screen
    /// is left showing the photo's average color: a flat, empty wallpaper.
    @Test func thePhotoLoadsForTheSizeTheScreenSettlesOn() async throws {
        let path = try makePhoto()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = DecodedPhotos.shared
        let small = CGSize(width: 300, height: 200), large = CGSize(width: 1500, height: 900)
        func loaded(_ s: CGSize) -> Bool { store.isDecoded(path, maxPixel: Int(max(s.width, s.height) * store.scale)) }

        let host = NSHostingView(rootView: PhotoWallpaper(path: path, size: small))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: small), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.rootView = PhotoWallpaper(path: path, size: large)
        host.layoutSubtreeIfNeeded()
        await wait { loaded(large) }
        #expect(loaded(large))
        window.close()
    }
}

@MainActor
struct StyleListPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1792, height: 1120)

    /// It used to be measured as 0×0, so it opened at the Dock's top and spilled down over it.
    @Test func theListIsMeasuredBeforeItOpens() {
        let (_, size) = StylePickerController.measured(Text("Focus").frame(width: 250, height: 260))
        #expect(size == CGSize(width: 250, height: 260))
    }

    @Test func theWholeListSitsAboveTheDock() {
        let size = CGSize(width: 250, height: 267)
        for mouse in [CGPoint(x: 900, y: 40), CGPoint(x: 5, y: 40), CGPoint(x: 1790, y: 40), CGPoint(x: 300, y: 700)] {
            let f = StylePickerController.frame(size: size, anchor: 77, mouse: mouse, screen: screen)
            #expect(f.size == size && f.minY >= 77)
            #expect(screen.contains(f))
        }
        #expect(StylePickerController.frame(size: size, anchor: 77, mouse: CGPoint(x: 900, y: 40), screen: screen).midX == 900)
    }
}

struct MacWallpaperTests {
    @Test func theMacsOwnWallpaperComesBackExactly() throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("Index-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: store) }
        let original = Data("an aerial video".utf8)
        try original.write(to: store)
        let saved = MacWallpaper.snapshot(of: store)
        try Data("our photo".utf8).write(to: store)
        #expect(MacWallpaper.putBack(saved, to: store))
        #expect(try Data(contentsOf: store) == original)
        // Nothing saved: nothing is touched.
        #expect(!MacWallpaper.putBack(nil, to: store))
        #expect(try Data(contentsOf: store) == original)
    }
}
