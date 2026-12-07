import Foundation
import Testing
@testable import CleanSpace

struct WindowLayoutTests {
    private func snap(_ title: String?) -> WindowSnapshot {
        WindowSnapshot(bundleID: "com.example", title: title, frame: .zero)
    }

    @Test func titleMatchesWinThenOrderFillsTheRest() {
        let saved = [snap("Inbox"), snap("Draft"), snap(nil)]
        let live: [String?] = ["Draft", "Something else", "Inbox"]
        let pairs = WindowMatcher.assign(snapshots: saved, liveTitles: live)
        #expect(pairs.map(\.0) == [0, 1, 2])
        #expect(pairs.map(\.1) == [2, 0, 1])
    }

    @Test func fewerLiveWindowsThanSaved() {
        let pairs = WindowMatcher.assign(snapshots: [snap("A"), snap("B")], liveTitles: ["B"])
        #expect(pairs.count == 1)
        #expect(pairs[0].0 == 1)
        #expect(pairs[0].1 == 0)
    }

    @Test func frameOnConnectedScreenIsKept() {
        let screens = [CGRect(x: 0, y: 25, width: 1440, height: 875)]
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(ScreenGeometry.fit(frame, into: screens) == frame)
    }

    @Test func frameOnMissingMonitorMovesToMainAndShrinks() {
        let main = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let lost = CGRect(x: 2000, y: 0, width: 2000, height: 1200) // was on an external display
        let fitted = ScreenGeometry.fit(lost, into: [main])
        #expect(main.contains(fitted))
        #expect(fitted.size == CGSize(width: 1440, height: 875))
    }

    @Test func oldWorkspaceJSONWithoutWindowsStillDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Work","apps":["com.apple.Safari"]}"#
        let ws = try JSONDecoder().decode(Workspace.self, from: Data(json.utf8))
        #expect(ws.name == "Work")
        #expect(ws.windows.isEmpty)
        #expect(ws.hideOthers)
    }
}
