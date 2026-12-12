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
