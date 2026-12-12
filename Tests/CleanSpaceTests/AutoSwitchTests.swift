import Foundation
import Testing
@testable import CleanSpace

struct AutoSwitchTests {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }()
    let known: Set<String> = ["minimal", "work", "media", "focus"]

    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    func rules(_ times: [(Int, String)], display: String? = nil) -> AutoSwitchRules {
        AutoSwitchRules(isOn: true, times: times.map { .init(minute: $0.0 * 60, styleID: $0.1) }, displayStyleID: display)
    }

    @Test func eachTimeSwitchesOnceAndAManualChoiceStaysUntilTheNext() {
        let r = rules([(18, "media"), (9, "work")])   // any order
        var s = AutoSwitcher()
        #expect(s.update(r, now: at(12, 10), external: false, current: "minimal", known: known, calendar: cal) == "work")
        // The user picks Focus by hand: nothing fights it…
        #expect(s.update(r, now: at(12, 11), external: false, current: "focus", known: known, calendar: cal) == nil)
        #expect(s.update(r, now: at(12, 17, 59), external: false, current: "focus", known: known, calendar: cal) == nil)
        // …until the next time comes.
        #expect(s.update(r, now: at(12, 18), external: false, current: "focus", known: known, calendar: cal) == "media")
        // Past midnight it's still the evening's style, not a new switch.
        #expect(s.update(r, now: at(13, 2), external: false, current: "minimal", known: known, calendar: cal) == nil)
        #expect(s.update(r, now: at(13, 9), external: false, current: "minimal", known: known, calendar: cal) == "work")
    }

    @Test func oneTimeRuleWorksEveryDay() {
        let r = rules([(9, "work")])
        var s = AutoSwitcher()
        _ = s.update(r, now: at(12, 9), external: false, current: "minimal", known: known, calendar: cal)
        #expect(s.update(r, now: at(13, 9), external: false, current: "media", known: known, calendar: cal) == "work")
    }

    @Test func anExternalDisplayWinsAndUnpluggingGoesBack() {
        let only = rules([], display: "work")
        var s = AutoSwitcher()
        #expect(s.update(only, now: at(12, 10), external: false, current: "minimal", known: known, calendar: cal) == nil)
        #expect(s.update(only, now: at(12, 10), external: true, current: "minimal", known: known, calendar: cal) == "work")
        #expect(s.update(only, now: at(12, 11), external: false, current: "work", known: known, calendar: cal) == "minimal")
        // Another style picked while plugged in is the user's: unplugging leaves it.
        _ = s.update(only, now: at(12, 12), external: true, current: "minimal", known: known, calendar: cal)
        #expect(s.update(only, now: at(12, 13), external: false, current: "media", known: known, calendar: cal) == nil)

        // With times too: the display holds over them, then the time takes over.
        let both = rules([(9, "focus"), (18, "media")], display: "work")
        var t = AutoSwitcher()
        #expect(t.update(both, now: at(12, 10), external: true, current: "minimal", known: known, calendar: cal) == "work")
        #expect(t.update(both, now: at(12, 18), external: true, current: "work", known: known, calendar: cal) == nil)
        #expect(t.update(both, now: at(12, 19), external: false, current: "work", known: known, calendar: cal) == "media")
    }

    @Test func offMeansOff_andDeletedStylesAreSkipped() {
        var r = rules([(9, "gone"), (8, "work")])
        var s = AutoSwitcher()
        #expect(s.update(r, now: at(12, 10), external: false, current: "minimal", known: known, calendar: cal) == "work")
        r.isOn = false
        #expect(s.update(r, now: at(13, 10), external: true, current: "minimal", known: known, calendar: cal) == nil)
    }

    @Test func aRelaunchDoesNotUndoAManualChoice() throws {
        let r = rules([(9, "work")])
        var s = AutoSwitcher()
        _ = s.update(r, now: at(12, 10), external: false, current: "minimal", known: known, calendar: cal)
        var again = try JSONDecoder().decode(AutoSwitcher.self, from: JSONEncoder().encode(s))
        #expect(again.update(r, now: at(12, 11), external: false, current: "focus", known: known, calendar: cal) == nil)
    }

    @Test func aLinkHoldsTheStyleUntilAuto() {
        let r = rules([(9, "work"), (18, "media")])
        var s = AutoSwitcher()
        _ = s.update(r, now: at(12, 10), external: false, current: "minimal", known: known, calendar: cal)
        s.hold(current: "work")
        // Focus is on: a time passing doesn't pull the user out of it.
        #expect(s.update(r, now: at(12, 18), external: false, current: "focus", known: known, calendar: cal) == nil)
        #expect(s.release(r, now: at(12, 19), external: false, current: "focus", known: known, calendar: cal) == "media")
        // Without rules it returns to the style from before.
        let off = AutoSwitchRules()
        s.hold(current: "minimal")
        s.hold(current: "focus")      // a second Focus right after the first
        #expect(s.release(off, now: at(12, 20), external: false, current: "media", known: known, calendar: cal) == "minimal")
        #expect(s.release(off, now: at(12, 20), external: false, current: "minimal", known: known, calendar: cal) == nil)
    }

    @Test func linksNameAStyle() {
        let styles = [(id: "focus", name: "Focus"), (id: "custom-1a", name: "Deep Work")]
        #expect(StyleLink.parse(URL(string: "cleanspace://style/focus")!, styles: styles) == .style("focus"))
        #expect(StyleLink.parse(URL(string: "cleanspace://style/Deep%20Work")!, styles: styles) == .style("custom-1a"))
        #expect(StyleLink.parse(URL(string: "cleanspace://style/auto")!, styles: styles) == .auto)
        #expect(StyleLink.parse(URL(string: "cleanspace://style/nope")!, styles: styles) == nil)
        #expect(StyleLink.parse(URL(string: "cleanspace://quit/focus")!, styles: styles) == nil)
        #expect(StyleLink.parse(URL(string: "https://style/focus")!, styles: styles) == nil)
    }
}
