import Foundation
import Testing
@testable import CleanSpace

@MainActor
struct DesktopCleanerTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func makeCleaner() throws -> DesktopCleaner {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        let cleaner = DesktopCleaner(source: root.appendingPathComponent("Desktop"),
                                     destinationRoot: root.appendingPathComponent("Out"))
        cleaner.rules = CleanupRule.defaults
        return cleaner
    }

    private func touch(_ name: String) {
        FileManager.default.createFile(atPath: root.appendingPathComponent("Desktop/\(name)").path, contents: Data())
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    @Test func rulesRouteByTypeAndScreenshotPrefix() throws {
        let cleaner = try makeCleaner()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(cleaner.destinationFolder(for: URL(fileURLWithPath: "/x/Screenshot 2026.png")) == "Screenshots")
        #expect(cleaner.destinationFolder(for: URL(fileURLWithPath: "/x/photo.JPG")) == "Images")
        #expect(cleaner.destinationFolder(for: URL(fileURLWithPath: "/x/report.pdf")) == "Documents")
        #expect(cleaner.destinationFolder(for: URL(fileURLWithPath: "/x/thing.xyz")) == "Other")
    }

    @Test func cleanAndUndo() throws {
        let cleaner = try makeCleaner()
        defer { try? FileManager.default.removeItem(at: root) }
        touch("a.pdf"); touch("b.png")

        let result = cleaner.cleanDesktop()
        #expect(result.moves.count == 2)
        #expect(exists("Out/Documents/a.pdf"))
        #expect(exists("Out/Images/b.png"))

        cleaner.undoLast()
        #expect(exists("Desktop/a.pdf"))
        #expect(exists("Desktop/b.png"))
    }

    @Test func licenseKeyFormat() async {
        let validator = OfflineFormatValidator()
        #expect(await validator.validate(key: "CS-AB12-CD34-EF56-GH78") != nil)
        #expect(await validator.validate(key: "nope") == nil)
    }
}
