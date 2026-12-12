import Foundation
import Testing
@testable import CleanSpace

struct AssemblyTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// `days` uses, one a day, the last `ago` days back.
    private func use(_ name: String, _ category: String = "Other", days: Int, opens: Int? = nil, ago: Int = 0) -> AppUse {
        AppUse(path: "/\(name).app", name: name, category: category,
               days: (0..<days).map { now.addingTimeInterval(-Double($0 + ago) * 86_400) }, opensPerDay: Double(opens ?? days * 5) / Double(max(1, days)))
    }

    /// Shaped like a real Mac: one browser all the time, a fan utility that opens at login,
    /// coding tools, a piano app, and a video editor left alone since the autumn.
    private var mac: [AppUse] {
        [use("Google Chrome", days: 88, opens: 2445), use("Macs Fan Control", days: 58, opens: 78),
         use("Spotify", "Music", days: 12, opens: 132, ago: 3), use("Firefox", "Productivity", days: 8, opens: 56, ago: 1),
         use("Synthesia", days: 6, opens: 30, ago: 3), use("CapCut", "Video", days: 6, opens: 172, ago: 80),
         use("Android Studio", "Developer Tools", days: 5, opens: 88, ago: 20), use("BlueJ", days: 3, opens: 91, ago: 8),
         use("Visual Studio Code", "Developer Tools", days: 1, opens: 7, ago: 20), use("Notes", "Productivity", days: 4, opens: 16, ago: 1)]
    }

    @Test func theProfileReadsWhatIsReallyUsed() {
        let p = UserProfile.make(from: mac, now: now)
        #expect(p.lines.first?.interest == .web)
        #expect(Set(p.active) == [.web, .music, .coding, .writing])
        #expect(p.lines.first { $0.interest == .coding }?.apps.contains("BlueJ") == true)
        #expect(!p.lines.flatMap(\.apps).contains("Macs Fan Control"))
    }

    @Test func somethingLeftLongAgoIsShownButOff() {
        let old = UserProfile.make(from: mac, now: now).lines.first { $0.interest == .creative }
        #expect(old?.isOld == true && old?.isOn == false)
        #expect(UserProfile.make(from: mac, now: now).lines.last?.interest == .creative)
    }

    @Test func oneAfternoonIsNotAnInterest() {
        #expect(UserProfile.make(from: [use("Steam", "Games", days: 1)], now: now).lines.isEmpty)
    }

    @Test func correctionsChangeTheDesktop() {
        var p = UserProfile.make(from: mac, now: now)
        let context = RecipeMaker.Context(apps: mac, now: now)
        #expect(RecipeMaker.make(p, context).widgets.contains { $0.kind == .nowPlaying })
        #expect(RecipeMaker.make(p, context).dock.contains("/Spotify.app"))
        p.lines[p.lines.firstIndex { $0.interest == .music }!].isOn = false
        #expect(!RecipeMaker.make(p, context).widgets.contains { $0.kind == .nowPlaying })
        #expect(!RecipeMaker.make(p, context).dock.contains("/Spotify.app"))
        p.add(.games)
        p.makeMain(.games)
        #expect(RecipeMaker.make(p, context).widgets.first == .init(kind: .games, weight: .main))
    }

    @Test func theDockLeavesOutHelpersThatOpenByThemselves() {
        let dock = RecipeMaker.make(UserProfile.make(from: mac, now: now), .init(apps: mac, browser: "/Google Chrome.app", now: now)).dock
        #expect(dock.first == "/Google Chrome.app")
        #expect(!dock.contains("/Macs Fan Control.app"))
        #expect(dock.filter { $0 == "/Google Chrome.app" }.count == 1)
    }

    /// Nothing known (Spotlight off, a brand-new Mac): still a whole desktop.
    @Test func anEmptyMacStillGetsADesktop() {
        let r = RecipeMaker.make(UserProfile.make(from: [], now: now), .init(currentDock: ["/Safari.app"], now: now))
        #expect(r.widgets.map(\.kind) == [.calendar, .clock, .weather])
        #expect(r.plan.last?.sizes.first == .small)
        #expect(r.widgets[0].weight == .main)
        #expect(r.dock == ["/Safari.app"])
    }

    @Test func googleWidgetsOnlyWithAnAccount() {
        for attempt in 0..<6 {
            let r = RecipeMaker.make(UserProfile.make(from: mac, now: now), .init(apps: mac, now: now), attempt: attempt)
            #expect(!r.widgets.contains { [.mail, .drive, .tasks, .keep].contains($0.kind) })
            #expect(r.widgets.count <= RecipeMaker.maxWidgets)
            #expect(r.widgets.filter { $0.weight == .main }.count == 1)
            #expect(Set(r.widgets.map(\.kind)).count == r.widgets.count)
        }
        #expect(RecipeMaker.make(UserProfile.make(from: mac, now: now), .init(hasGoogle: true, now: now)).widgets[0].kind == .mail)
    }

    @Test func anotherSuggestionIsReallyDifferent() {
        let photos = (0..<4).map { PhotoChoice(id: "p\($0)", luminance: 0.4 + Double($0) / 50, busyness: 0.2, pixelWidth: 4000) }
        let p = UserProfile.make(from: mac, now: now)
        let r = (0..<3).map { RecipeMaker.make(p, .init(apps: mac, photos: photos, now: now), attempt: $0) }
        #expect(Set(r.map(\.photoID)).count == 3)
        #expect(r[1].widgets.count < r[0].widgets.count)
        #expect(r[2].widgets[0].kind != r[0].widgets[0].kind)
    }

    @Test func photosInUseOrTooSmallComeLast() {
        let photos = [PhotoChoice(id: "used", luminance: 0.5, busyness: 0.1, pixelWidth: 5000, isUsed: true),
                      PhotoChoice(id: "small", luminance: 0.5, busyness: 0.1, pixelWidth: 1920),
                      PhotoChoice(id: "good", luminance: 0.45, busyness: 0.2, pixelWidth: 5000)]
        #expect(RecipeMaker.photo(for: [.web], from: photos, attempt: 0)?.id == "good")
    }

    @Test func aVividPictureDoesNotLead() {
        let photos = [PhotoChoice(id: "balloons", luminance: 0.5, busyness: 0.1, colorfulness: 1, pixelWidth: 5000),
                      PhotoChoice(id: "hills", luminance: 0.35, busyness: 0.2, pixelWidth: 5000)]
        #expect(RecipeMaker.photo(for: [.web], from: photos, attempt: 0)?.id == "hills")
    }

    @Test func tipsIsNotStudying() {
        #expect(Interest.of(use("Tips", "Education", days: 5)) == nil)
        #expect(Interest.of(use("Moodle", "Education", days: 5)) == .studying)
    }

    /// Claude will send this as JSON.
    @Test func aRecipeSurvivesJSON() throws {
        let r = RecipeMaker.make(UserProfile.make(from: mac, now: now), .init(apps: mac, now: now))
        #expect(try JSONDecoder().decode(DeskRecipe.self, from: JSONEncoder().encode(r)) == r)
    }
}

struct UninstallTests {
    @Test func onlyWhatWasNamedMovesAndFailuresAreReported() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uninstall-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = dir.appendingPathComponent("data"), app = dir.appendingPathComponent("App.app"), other = dir.appendingPathComponent("mine.txt")
        for d in [data, app] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try Data().write(to: other)
        struct Locked: Error {}
        let left = Uninstaller.trash([data, app, dir.appendingPathComponent("gone")]) { url in
            if url == app { throw Locked() }
            try FileManager.default.removeItem(at: url)
        }
        #expect(left == [app])
        #expect(!FileManager.default.fileExists(atPath: data.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func onlyThePermissionsTheDesktopUses() {
        #expect(Permission.needed(for: [.clock, .weather], replacesDock: false) == [.location])
        #expect(Permission.needed(for: [.calendar, .mail], replacesDock: true) == [.calendar, .accessibility])
    }
}
