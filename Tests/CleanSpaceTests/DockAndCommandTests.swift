import Foundation
import SwiftUI
import Testing
@testable import CleanSpace

struct DockDefaultsTests {
    // A typical Dock: browser, dev tools, chat, a Chrome web app for music, a game.
    let base = ["/A/Chrome.app", "/A/Code.app", "/A/Terminal.app", "/A/WhatsApp.app",
                "/U/Chrome Apps/Spotify.app", "/A/Notes.app", "/A/Steam Game.app", "/A/Figma.app", "/A/Mail.app"]

    func info(_ path: String) -> DockDefaults.AppInfo {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        switch name {
        case "WhatsApp": return .init(category: "public.app-category.social-networking", bundleID: "net.whatsapp.WhatsApp", name: name)
        case "Steam Game": return .init(category: "public.app-category.action-games", bundleID: "x.game", name: name)
        case "Spotify": return .init(category: nil, bundleID: "com.google.Chrome.app.abc", name: name)
        default: return .init(category: "public.app-category.productivity", bundleID: "x.\(name)", name: name)
        }
    }

    func apps(_ style: String, extras: [String] = []) -> [String] {
        DockDefaults.apps(for: style, base: base, browser: "/A/Chrome.app", extras: extras, info: info)
    }

    @Test func workKeepsTheWholeDock() { #expect(apps("work") == base) }

    @Test func focusDropsChatGamesAndMedia() {
        let focus = apps("focus", extras: ["/A/Reminders.app"])
        #expect(!focus.contains("/A/WhatsApp.app"))
        #expect(!focus.contains("/A/Steam Game.app"))
        #expect(!focus.contains("/U/Chrome Apps/Spotify.app"))
        #expect(focus.contains("/A/Code.app") && focus.last == "/A/Reminders.app")
    }

    @Test func mediaFindsWebAppsByName() {
        #expect(apps("media") == ["/A/Chrome.app", "/U/Chrome Apps/Spotify.app"])
    }

    @Test func gamingStartsWithTheBrowserAndGames() {
        #expect(apps("gaming") == ["/A/Chrome.app", "/A/Steam Game.app"])
    }

    @Test func minimalIsShortAndCalm() {
        let minimal = apps("minimal")
        #expect(minimal.count <= DockDefaults.minimalCount)
        #expect(minimal.first == "/A/Chrome.app")
        #expect(!minimal.contains("/A/WhatsApp.app"))
    }

    @Test func stylesAreActuallyDifferent() {
        let lists = ["minimal", "focus", "media", "gaming", "work"].map { apps($0) }
        #expect(Set(lists.map { $0.joined(separator: ",") }).count == lists.count)
    }
}

struct CommandSearchTests {
    @Test func rankingOrder() {
        let exact = CommandSearch.score("notes", "Notes")!
        let prefix = CommandSearch.score("spo", "Spotify")!
        let initials = CommandSearch.score("vsc", "Visual Studio Code")!
        let word = CommandSearch.score("code", "Visual Studio Code")!
        let inside = CommandSearch.score("tif", "Spotify")!
        let fuzzy = CommandSearch.score("sfy", "Spotify")!
        #expect(exact > prefix && prefix > initials && initials > word && word > inside && inside > fuzzy)
        #expect(CommandSearch.score("xyz", "Spotify") == nil)
        #expect(CommandSearch.score("cafe", "Café") == 1000)
    }

    @Test func usageLiftsAppsYouUseInThisStyle() {
        var src = CommandSources()
        src.apps = [AppEntry(path: "/A/Slack.app", name: "Slack", category: "Business"),
                    AppEntry(path: "/A/Sketch.app", name: "Sketch", category: "Graphics")]
        src.usage = { $0 == "/A/Sketch.app" ? 20 : 0 }
        let first = CommandSearch.results(for: "s", in: src).first?.items.first
        #expect(first?.title == "Sketch")
    }

    @Test func emptyQuerySuggestsThisStylesApps() {
        var src = CommandSources()
        src.styles = StylePresets.all
        src.activeStyleID = "focus"
        src.suggested = ["/A/Notes.app"]
        let sections = CommandSearch.results(for: "", in: src)
        #expect(sections.first?.title == "Suggested in Focus")
        #expect(sections.first { $0.title == "Styles" }?.items.contains { $0.action == .applyStyle("focus") } == false)
    }

    @Test func stylesAndWebAreFound() {
        var src = CommandSources()
        src.styles = StylePresets.all
        let sections = CommandSearch.results(for: "gaming", in: src)
        #expect(sections.first?.items.first?.action == .applyStyle("gaming"))
        #expect(sections.last?.title == "Web")
        let web = CommandSearch.webItems("github.com")
        #expect(web.first?.action == .openURL(URL(string: "https://github.com")!))
        #expect(!CommandSearch.looksLikeURL("hello world"))
        #expect(!CommandSearch.looksLikeURL("v1.2"))
    }
}

struct EdgeBubbleTests {
    @Test func sitsOnTheBottomEdgeWithFlares() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 60)
        let path = EdgeBubble(radius: 20, flare: 14).path(in: rect)
        let box = path.boundingRect
        #expect(abs(box.maxY - 60) < 0.5)        // flush with the bottom
        #expect(abs(box.minX) < 0.5 && abs(box.maxX - 400) < 0.5)   // flares reach the full width at the edge
        #expect(!path.contains(CGPoint(x: 2, y: 30)))   // but the body is narrower above the edge
        #expect(path.contains(CGPoint(x: 200, y: 30)))
    }
}

struct DockSpaceTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    @Test func maximizedWindowStopsAtTheDock() {
        let window = CGRect(x: 0, y: 25, width: 1728, height: 1092)
        #expect(DockSpace.fitted(window, screen: screen, reserved: 80) == CGRect(x: 0, y: 25, width: 1728, height: 1012))
    }

    @Test func windowsAboveTheDockOrPlacedByHandAreLeftAlone() {
        #expect(DockSpace.fitted(CGRect(x: 100, y: 100, width: 800, height: 600), screen: screen, reserved: 80) == nil)
        // Dragged partly behind the Dock, but not reaching the bottom edge: the user's choice.
        #expect(DockSpace.fitted(CGRect(x: 100, y: 500, width: 800, height: 580), screen: screen, reserved: 80) == nil)
        // Auto-hiding Dock reserves nothing.
        #expect(DockSpace.fitted(CGRect(x: 0, y: 25, width: 1728, height: 1092), screen: screen, reserved: 0) == nil)
        // A small window sitting at the bottom would become useless if trimmed.
        #expect(DockSpace.fitted(CGRect(x: 0, y: 960, width: 400, height: 157), screen: screen, reserved: 80) == nil)
    }
}

struct FileResultsTests {
    @Test func filesSitBetweenResultsAndWeb() {
        var src = CommandSources()
        src.apps = [AppEntry(path: "/A/Pages.app", name: "Pages", category: "Productivity")]
        src.files = ["/Users/me/Documents/Pages notes.txt"]
        let titles = CommandSearch.results(for: "pages", in: src).map(\.title)
        #expect(titles == ["Results", "Files", "Web"])
    }

    @Test func noisyPathsAreSkipped() {
        #expect(FileSearcher.isUseful("/Users/me/Documents/Plan.pdf"))
        #expect(!FileSearcher.isUseful("/Users/me/Library/Caches/x.db"))
        #expect(!FileSearcher.isUseful("/Users/me/.config/x"))
        #expect(!FileSearcher.isUseful("/Users/me/code/app/node_modules/a/b.js"))
    }
}

struct FullScreenAndMenuStripTests {
    @Test func windowsTiledNearTheBottomAreTrimmedToo() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        // macOS leaves a few points for its (hidden) Dock when tiling.
        let tiled = CGRect(x: 864, y: 25, width: 864, height: 1088)
        #expect(DockSpace.fitted(tiled, screen: screen, reserved: 80)?.maxY == 1037)
    }

    @Test func menuTraysFloatBesideTheDock() throws {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        // A floating Dock, and one flush with the bottom edge.
        for dock in [CGRect(x: 564, y: 4, width: 600, height: 68), CGRect(x: 564, y: 0, width: 600, height: 76)] {
            let right = try #require(AppMenuStripController.frame(.right, screen: screen, dockFrame: dock, reserved: dock.maxY))
            let left = try #require(AppMenuStripController.frame(.left, screen: screen, dockFrame: dock, reserved: dock.maxY))
            for tray in [left, right] {
                // Air on every side: the Dock, the screen's edges, and the windows above.
                #expect(!tray.intersects(dock.insetBy(dx: -8, dy: 0)))
                #expect(tray.minY >= 4 && tray.maxY <= dock.maxY)
                #expect(tray.minX >= 8 && tray.maxX <= screen.maxX - 8)
                #expect(tray.height >= 44)
            }
        }
        // A Dock reaching nearly to the edge leaves no useful room on that side.
        let wide = CGRect(x: 100, y: 0, width: 1450, height: 80)
        #expect(AppMenuStripController.frame(.right, screen: screen, dockFrame: wide, reserved: 80) == nil)
        #expect(AppMenuStripController.frame(.left, screen: screen, dockFrame: wide, reserved: 80) == nil)
        // Nothing reserved (auto-hide, full screen): no tray.
        #expect(AppMenuStripController.frame(.right, screen: screen, dockFrame: wide, reserved: 0) == nil)
    }

    @Test func eachStripBelongsToTheWindowSnappedAboveIt() {
        // Top-left coordinates; the strips are the bottom 80pt either side of the Dock.
        let left = CGRect(x: 4, y: 1037, width: 556, height: 80)
        let right = CGRect(x: 1168, y: 1037, width: 556, height: 80)
        let chrome = StripOwners.Window(pid: 1, frame: CGRect(x: 0, y: 25, width: 864, height: 1012))
        let code = StripOwners.Window(pid: 2, frame: CGRect(x: 864, y: 25, width: 864, height: 1012))
        let r = StripOwners.assign(left: left, right: right, windows: [code, chrome], front: 2)
        #expect(r.left == 1 && r.right == 2)

        // One maximized window: its menus on the right only.
        let full = StripOwners.Window(pid: 3, frame: CGRect(x: 0, y: 25, width: 1728, height: 1012))
        let m = StripOwners.assign(left: left, right: right, windows: [full], front: 3)
        #expect(m.left == nil && m.right == 3)

        // A small floating window owns no strip; the front app gets the right one.
        let small = StripOwners.Window(pid: 4, frame: CGRect(x: 300, y: 200, width: 500, height: 400))
        let f = StripOwners.assign(left: left, right: right, windows: [small], front: 4)
        #expect(f.left == nil && f.right == 4)

        // The front-most window wins where windows overlap.
        let behind = StripOwners.Window(pid: 5, frame: CGRect(x: 0, y: 25, width: 900, height: 1012))
        #expect(StripOwners.owner(of: left, windows: [chrome, behind]) == 1)
    }

    @Test func menuShortcutsReadLikeTheMenuBar() {
        #expect(AppMenuReader.shortcut(char: "s", modifiers: 0) == "⌘S")
        #expect(AppMenuReader.shortcut(char: "S", modifiers: 1) == "⇧⌘S")
        #expect(AppMenuReader.shortcut(char: "f", modifiers: 4) == "⌃⌘F")
        #expect(AppMenuReader.shortcut(char: "x", modifiers: 8 | 2) == "⌥X")
        #expect(AppMenuReader.shortcut(char: nil, modifiers: 0) == nil)
        #expect(AppMenuReader.shortcut(char: "\u{0}", modifiers: 0) == nil)
    }

    @Test func onlyTheOwningProcessesWatchdogRestores() {
        #expect(TakeoverWatchdog.shouldRestore(owner: 100, watched: 100))
        #expect(!TakeoverWatchdog.shouldRestore(owner: 200, watched: 100))
        #expect(TakeoverWatchdog.shouldRestore(owner: nil, watched: 100))
    }
}
