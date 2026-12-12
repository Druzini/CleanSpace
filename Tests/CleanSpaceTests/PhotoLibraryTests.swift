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

struct PhotoAnalysisTests {
    private static func canvas(_ draw: (CGContext, Int, Int) -> Void) throws -> CGImage {
        let w = 1600, h = 1000
        let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(ctx, w, h)
        return try #require(ctx.makeImage())
    }

    private static func hex(_ v: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// Dark trees in photo columns 0–3 and 12–15, a bright path in columns 6–9, mid green between.
    static func forest() throws -> CGImage {
        try canvas { ctx, w, h in
            ctx.setFillColor(hex(0x506040)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(hex(0x101810))
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: h)); ctx.fill(CGRect(x: 1200, y: 0, width: 400, height: h))
            ctx.setFillColor(hex(0xF0D8A0)); ctx.fill(CGRect(x: 600, y: 0, width: 400, height: h))
        }
    }

    /// Bright sky above `split` (from the top), dark land below.
    static func twoBands(split: Double) throws -> CGImage {
        try canvas { ctx, w, h in
            let land = CGFloat(Double(h) * (1 - split))
            ctx.setFillColor(hex(0xC8B0A0)); ctx.fill(CGRect(x: 0, y: land, width: CGFloat(w), height: CGFloat(h) - land))
            ctx.setFillColor(hex(0x181818)); ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(w), height: land))
        }
    }

    @Test func findsMassesAndLight() async throws {
        let a = try #require(await PhotoAnalyzer.analysis(of: try Self.forest()))
        #expect(a.version == 3)
        #expect(a.mass(column: 1, row: 5) > 0.6 && a.mass(column: 14, row: 5) > 0.6)
        #expect(a.light(column: 7, row: 5) > 0.6)
        #expect(a.mass(column: 7, row: 5) < 0.2 && a.light(column: 1, row: 5) < 0.2)
        #expect(a.brightness?.count == PhotoAnalysis.columns * PhotoAnalysis.rows)
    }

    @Test func findsTheHorizon() async throws {
        let a = try #require(await PhotoAnalyzer.analysis(of: try Self.twoBands(split: 0.55)))
        #expect(abs((a.horizon ?? -1) - 0.55) < 0.08)
        #expect(a.mass(column: 8, row: 8) > 0.6)
    }

    @Test func version2AnalysisStillDecodes() throws {
        let v2 = ##"{"version":2,"luminance":0.3,"topLuminance":0.2,"palette":["#000000"],"colorfulness":0.1,"warmth":0,"interest":[],"subjects":[],"mood":["dark"]}"##
        let a = try JSONDecoder().decode(PhotoAnalysis.self, from: Data(v2.utf8))
        #expect(a.version < PhotoAnalysis.currentVersion && a.mass == nil && a.mass(column: 0, row: 0) == 0)
    }

    /// A dark-blue photo with one bright, detailed patch in the upper right.
    private static func scene() throws -> CGImage {
        let w = 1600, h = 1000
        let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.08, blue: 0.25, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // CoreGraphics origin is bottom-left: this is the top-right area.
        for i in 0..<20 {
            ctx.setFillColor(i % 2 == 0 ? CGColor(srgbRed: 1, green: 0.6, blue: 0.1, alpha: 1)
                                        : CGColor(srgbRed: 1, green: 1, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 1100 + i * 20, y: 650, width: 20, height: 250))
        }
        return try #require(ctx.makeImage())
    }

    @Test func findsBrightnessColorsAndTheBusyCorner() async throws {
        let a = try #require(await PhotoAnalyzer.analysis(of: try Self.scene()))
        #expect(a.isDark)
        #expect(a.mood.contains(.dark) && a.mood.contains(.calm))
        #expect((3...5).contains(a.palette.count))
        #expect(a.palette.first == "#0D1440")   // the background, most common first
        // Stripes at x 1100–1500 of 1600, top 10–35%: columns 11–14, rows 1–3.
        #expect(!a.isQuiet(column: 12, row: 2))
        #expect(a.isQuiet(column: 2, row: 7))
        #expect(a.quietShare > 0.7)
        #expect(a.interest.count == PhotoAnalysis.columns * PhotoAnalysis.rows)
    }

    @MainActor @Test func importAnalysesOnceAndStores() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cs-analysis-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("in")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: try Self.scene())
        try #require(rep.representation(using: .png, properties: [:])).write(to: source.appendingPathComponent("a.png"))

        let library = PhotoLibrary(folder: root.appendingPathComponent("lib"))
        await library.importFolder(source)
        let photo = try #require(library.photos.first)
        #expect(library.analysis(of: photo)?.isDark == true)
        #expect(library.analysis(atPath: library.url(of: photo).path) != nil)
        let reopened = PhotoLibrary(folder: root.appendingPathComponent("lib"))
        #expect(reopened.analysis(of: photo) == library.analysis(of: photo))
    }
}
