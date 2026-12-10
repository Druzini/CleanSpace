import AppKit
import Foundation
import Testing
@testable import CleanSpace

struct PhotoLibraryTests {
    @Test(arguments: [
        ("garrett-parker-DlkF4-dbCOU-unsplash.jpg", "Garrett Parker", "DlkF4-dbCOU"),
        ("garrett-parker-DlkF4-dbCOU-unsplash (1).jpg", "Garrett Parker", "DlkF4-dbCOU"),
        ("stefan-stefancik--g7axSVst6Y-unsplash.jpg", "Stefan Stefancik", "-g7axSVst6Y"),
        ("zac-ong-_q4-ykeXOPE-unsplash.jpg", "Zac Ong", "_q4-ykeXOPE"),
        ("nasa-V4ZksNimxLk-unsplash.jpg", "NASA", "V4ZksNimxLk"),
    ])
    func readsUnsplashCredit(file: String, name: String, id: String) {
        let credit = PhotoLibrary.parseCredit(file)
        #expect(credit.photographer == name)
        #expect(credit.unsplashID == id)
    }

    @Test func otherNamesHaveNoCredit() {
        #expect(PhotoLibrary.parseCredit("IMG_1234.jpg").photographer == nil)
        #expect(PhotoLibrary.parseCredit("beach.png").unsplashID == nil)
    }

    @MainActor @Test func importSkipsDuplicatesAndMakesPreviews() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cs-photos-\(UUID().uuidString)")
        let source = root.appendingPathComponent("in")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try Self.png(width: 1200, height: 800, red: 1)
        let b = try Self.png(width: 900, height: 1600, red: 0)
        try a.write(to: source.appendingPathComponent("jane-doe-AbCdEfGhIjK-unsplash.png"))
        try a.write(to: source.appendingPathComponent("jane-doe-AbCdEfGhIjK-unsplash (1).png"))
        try b.write(to: source.appendingPathComponent("tall.png"))
        try Data("not an image".utf8).write(to: source.appendingPathComponent("notes.txt"))

        let library = PhotoLibrary(folder: root.appendingPathComponent("lib"))
        let first = await library.importFolder(source)
        #expect(first == .init(added: 2, duplicates: 1, failed: 0))
        let again = await library.importFolder(source)
        #expect(again == .init(added: 0, duplicates: 3, failed: 0))

        let jane = try #require(library.photos.first { $0.photographer == "Jane Doe" })
        #expect(jane.pixelWidth == 1200 && jane.pixelHeight == 800)
        #expect(FileManager.default.fileExists(atPath: library.url(of: jane).path))
        #expect(FileManager.default.fileExists(atPath: library.previewURL(of: jane).path))

        // The list survives a restart.
        let reopened = PhotoLibrary(folder: root.appendingPathComponent("lib"))
        #expect(reopened.photos.map(\.id) == library.photos.map(\.id))
    }

    private static func png(width: Int, height: Int, red: CGFloat) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(red: red, green: 0.4, blue: 0.6, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
