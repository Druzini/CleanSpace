import Foundation
import Testing
@testable import CleanSpace

struct AppFoldersTests {
    private func app(_ name: String, _ category: String, used: TimeInterval? = nil) -> AppEntry {
        AppEntry(path: "/\(name).app", name: name, category: category, lastUsed: used.map(Date.init(timeIntervalSince1970:)))
    }

    @Test func smallCategoriesShareAFolder() {
        let folders = AppFolders.make([app("TV", "Video"), app("Music", "Music"), app("Photos", "Photography"),
                                       app("Books", "Books"), app("Maps", "Travel"), app("Odd", ""), app("Plain", "Other")])
        #expect(folders.map(\.name) == ["Media", "Learning", "Life", "Other"])
        #expect(folders[0].apps.count == 3)
        #expect(folders.reduce(0) { $0 + $1.apps.count } == 7)
    }

    /// Whatever is installed, all folders fit the window without scrolling.
    @Test func foldersAlwaysFitOneScreen() {
        let all = ["Productivity", "Business", "Finance", "Utilities", "Utility", "Developer Tools", "Video", "Music", "Photography",
                   "Social Networking", "Education", "News", "Travel", "Weather", "Games", "Chrome Apps", "Other", "", "Something New"]
        #expect(AppFolders.make(all.map { app($0 + "App", $0) }).count <= AppFolders.columns * AppFolders.rows)
    }

    @Test func aFolderShowsTheAppsInUseFirst() {
        let f = AppFolders.make([app("Alpha", "Games"), app("Beta", "Games", used: 10), app("Gamma", "Games", used: 20)])[0]
        #expect(f.front.map(\.name) == ["Gamma", "Beta", "Alpha"])
        #expect(f.apps.map(\.name) == ["Alpha", "Beta", "Gamma"])   // opened: by name
    }

    @Test func recentSkipsTheDockAndAppsNeverOpened() {
        let apps = [app("A", "Other", used: 1), app("B", "Other", used: 3), app("C", "Other", used: 2), app("D", "Other")]
        #expect(AppFolders.recent(apps, inDock: ["/B.app"], count: 7).map(\.name) == ["C", "A"])
        #expect(AppFolders.recent(apps, inDock: [], count: 1).map(\.name) == ["B"])
    }

    @Test func longFoldersSplitIntoPages() {
        #expect(AppFolders.pages(Array(0..<40), size: 28).map(\.count) == [28, 12])
        #expect(AppFolders.pages(Array(0..<28), size: 28).map(\.count) == [28])
        #expect(AppFolders.pages([Int](), size: 28).isEmpty)
    }

    @Test func searchPutsNamesThatStartWithTheQueryFirst() {
        let apps = [app("App Store", "Other"), app("Keynote", "Other"), app("Notes", "Other")]
        #expect(AppFolders.search(apps, "no").map(\.name) == ["Notes", "Keynote"])
    }
}
