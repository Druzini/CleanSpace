import Foundation
import AppKit
import Testing
@testable import CleanSpace

struct HomeGridTests {
    private func widget(_ col: Int, _ row: Int, _ size: WidgetSize = .small) -> WidgetInstance {
        WidgetInstance(kind: .notes, col: col, row: row, size: size)
    }

    @Test func overlapDetection() {
        let a = CellRect(col: 0, row: 0, w: 2, h: 2)   // plain rect maths: any units
        #expect(a.intersects(CellRect(col: 1, row: 1, w: 2, h: 2)))
        #expect(!a.intersects(CellRect(col: 2, row: 0, w: 2, h: 2)))   // touching edges is fine
    }

    @Test func firstFreeSlotSkipsOccupiedCells() {
        let taken = [widget(0, 0, .medium)]
        let slot = HomeGrid.firstFreeSlot(for: .small, among: taken, columns: 16, rows: 8)
        #expect(slot?.col == 8 && slot?.row == 0)
    }

    @Test func noSlotWhenGridIsFull() {
        let taken = [widget(0, 0, .large)]
        #expect(HomeGrid.firstFreeSlot(for: .small, among: taken, columns: 4, rows: 4) == nil)
    }

    @Test func normalizeMovesWidgetsOffASmallerScreen() {
        let widgets = [widget(0, 0), widget(12, 0)]   // second one was on a wide display
        let result = HomeGrid.normalized(widgets, columns: 8, rows: 4)
        #expect(result[0].col == 0)
        #expect(result.allSatisfy { HomeGrid.fits($0.rect, columns: 8, rows: 4) })
        #expect(!result[0].rect.intersects(result[1].rect))
    }

    @Test @MainActor func storeMoveRejectsCollisions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HomeStore(fileURL: file)
        store.widgets = [widget(0, 0), widget(4, 0)]
        let first = store.widgets[0].id
        #expect(!store.move(first, col: 4, row: 0))   // occupied
        #expect(store.move(first, col: 0, row: 4))
        #expect(store.widgets[0].row == 4)
    }

    @Test @MainActor func resizeFallsBackToAFreeSpot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HomeStore(fileURL: file)
        store.widgets = [widget(0, 0), widget(2, 0)]
        let first = store.widgets[0].id
        #expect(store.resize(first, to: .medium))     // can't grow in place → moves
        let resized = store.widgets.first { $0.id == first }!
        #expect(resized.size == .medium)
        #expect(!resized.rect.intersects(store.widgets[1].rect))
    }
}

struct DockOrderingTests {
    @Test func insertMovesExistingAndAppendsNew() {
        let list = ["/A.app", "/B.app", "/C.app"]
        #expect(DockOrdering.insert(["/C.app"], before: "/A.app", into: list) == ["/C.app", "/A.app", "/B.app"])
        #expect(DockOrdering.insert(["/D.app/"], before: nil, into: list) == ["/A.app", "/B.app", "/C.app", "/D.app"])
    }

    @Test func parsesSystemDockTiles() {
        let tiles: [[String: Any]] = [
            ["tile-data": ["file-data": ["_CFURLString": "file:///Applications/Safari.app/", "_CFURLStringType": 15]]],
            ["tile-data": ["file-label": "broken"]],
            ["tile-data": ["file-data": ["_CFURLString": "file:///System/Applications/Mail.app/"]]],
        ]
        #expect(DockOrdering.parseSystemDock(tiles) == ["/Applications/Safari.app", "/System/Applications/Mail.app"])
    }
}

struct MiscTests {
    @Test func weatherCodes() {
        #expect(WeatherCode.describe(0).symbol == "sun.max.fill")
        #expect(WeatherCode.describe(63).text == "Rain")
        #expect(WeatherCode.describe(96).symbol == "cloud.bolt.rain.fill")
    }

    @Test func appCategoryNames() {
        #expect(AppCatalog.categoryName("public.app-category.developer-tools") == "Developer Tools")
        #expect(AppCatalog.categoryName("public.app-category.puzzle-games") == "Games")
    }

    @Test func greetings() {
        #expect(ClockWidget.greeting(hour: 8) == "Good morning")
        #expect(ClockWidget.greeting(hour: 23) == "Good night")
    }
}

struct WeatherTests {
    @Test func aTimeZonesWeatherIsReplacedAsSoonAsTheLocationIsKnown() {
        let now = Date()
        var report = WeatherReport.sample(now: now)
        report.isCurrentLocation = false
        func fresh(_ s: WeatherSource, _ allowed: Bool) -> Bool { WeatherLoader.isFresh(report, for: s, locationAllowed: allowed, now: now) }
        #expect(fresh(.automatic, false))
        #expect(!fresh(.automatic, true))           // just allowed: fetch again for the real place
        #expect(fresh(.city("Haifa"), true))
        report.isCurrentLocation = true
        #expect(fresh(.automatic, true))
        #expect(!WeatherLoader.isFresh(report, for: .automatic, locationAllowed: true, now: now.addingTimeInterval(1500)))
    }

    /// A trimmed Open-Meteo response (UTC+2), as the widget requests it.
    let json = """
    {"utc_offset_seconds":7200,
     "current":{"temperature_2m":21.4,"apparent_temperature":20.1,"weather_code":2,"wind_speed_10m":9.0,"relative_humidity_2m":63,"is_day":0},
     "hourly":{"time":["2026-12-08T09:00","2026-12-08T10:00","2026-12-08T11:00","2026-12-08T12:00"],
               "temperature_2m":[18.0,19.5,21.0,22.4],"weather_code":[3,2,61,0],
               "precipitation_probability":[0,null,55,5],"is_day":[1,1,1,1]},
     "daily":{"time":["2026-12-08","2026-12-09"],"weather_code":[61,0],
              "temperature_2m_max":[23.0,25.5],"temperature_2m_min":[14.2,15.0],
              "precipitation_probability_max":[60,null]}}
    """

    @Test func parsesTheForecastFromTheCurrentHourOn() throws {
        // 10:30 local (UTC+2) → the 10:00 hour is "now", 09:00 is gone.
        let now = ISO8601DateFormatter().date(from: "2026-12-08T08:30:00Z")!
        let r = try WeatherParser.parse(Data(json.utf8), place: "Haifa", fahrenheit: false, now: now)
        #expect(r.place == "Haifa")
        #expect(r.temperature == 21.4 && r.humidity == 63 && !r.isDay)
        #expect(r.hours.map(\.temperature) == [19.5, 21.0, 22.4])
        #expect(r.hours.map(\.rain) == [0, 55, 5])          // a missing probability reads as 0
        #expect(r.days.count == 2 && r.days[1].rain == 0)
        #expect(r.today?.high == 23.0 && r.today?.low == 14.2)
    }

    @Test func automaticLocationStartsFromTheTimeZone() {
        #expect(WeatherLocator.city(fromTimeZone: "Asia/Jerusalem") == "Jerusalem")
        #expect(WeatherLocator.city(fromTimeZone: "America/New_York") == "New York")
        #expect(WeatherLocator.city(fromTimeZone: "America/Argentina/Buenos_Aires") == "Buenos Aires")
        #expect(WeatherLocator.city(fromTimeZone: "UTC") == nil)
        #expect(WeatherLocator.city(fromTimeZone: "Etc/GMT+2") == nil)
        #expect(WeatherSource(city: "  ") == .automatic)
        #expect(WeatherSource(city: " Paris ") == .city("Paris"))
    }

    @Test func unitsFollowTheSettingOrTheMac() {
        #expect(WeatherUnits.fahrenheit(setting: "f"))
        #expect(!WeatherUnits.fahrenheit(setting: "c"))
        #expect(WeatherUnits.fahrenheit(setting: "") == (Locale.current.measurementSystem == .us))
    }

    @Test func nightUsesMoonSymbols() {
        #expect(WeatherCode.describe(0, isDay: false).symbol == "moon.stars.fill")
        #expect(WeatherCode.describe(2, isDay: false).symbol == "cloud.moon.fill")
        #expect(WeatherCode.describe(3, isDay: false).symbol == "cloud.fill")
    }

    @Test func dayRangesSitOnTheWeeksScale() {
        let span = TemperatureColor.span(low: 15, high: 25, weekLow: 10, weekHigh: 30)
        #expect(span == 0.25...0.75)
        // Out-of-range values are clamped; a flat week doesn't divide by zero.
        #expect(TemperatureColor.span(low: 5, high: 40, weekLow: 10, weekHigh: 30) == 0...1)
        #expect(TemperatureColor.span(low: 20, high: 20, weekLow: 20, weekHigh: 20) == 0...0)
    }
}

struct CalendarTests {
    let cal = Calendar(identifier: .gregorian)
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10, minute: 30))! }
    func at(_ day: Int, _ hour: Double) -> Date { cal.startOfDay(for: now).addingTimeInterval(Double(day) * 86_400 + hour * 3600) }
    func event(_ id: String, _ day: Int, _ start: Double, _ end: Double, allDay: Bool = false, calendar: String = "work") -> EventRow {
        EventRow(id: id, title: id, start: at(day, start), end: at(day, end), allDay: allDay, color: .blue, calendarID: calendar)
    }

    @Test func agendaFindsNowNextAndGroupsDays() {
        let events = [event("past", 0, 8, 9), event("standup", 0, 10, 11), event("lunch", 0, 13, 14),
                      event("gym", 1, 8, 9), event("holiday", 1, 0, 24, allDay: true), event("far", 5, 9, 10)]
        let a = CalendarAgenda(events: events, now: now, days: 3, calendar: cal)
        #expect(a.current?.id == "standup")
        #expect(a.next?.id == "lunch")
        #expect(a.days.map { $0.events.map(\.id) } == [["standup", "lunch"], ["holiday", "gym"]])   // all-day first
        #expect(a.later?.id == "far")
    }

    @Test func hiddenCalendarsAndEmptyDays() {
        let events = [event("private", 0, 12, 13, calendar: "home"), event("tomorrow", 1, 9, 10)]
        let a = CalendarAgenda(events: events, now: now, days: 1, hidden: ["home"], calendar: cal)
        #expect(a.isEmpty)
        #expect(a.later?.id == "tomorrow")      // "Next: …" on a free day
        #expect(a.current == nil && a.next == nil)
    }

    @Test func aBiggerCalendarKeepsGoingPastItsDaysUntilItIsFull() {
        let events = (0..<12).map { event("e\($0)", $0, 12, 13) }
        func shown(_ size: WidgetSize) -> [String] {
            CalendarAgenda(events: events, now: now, days: 1, atLeast: CalendarAgenda.capacity(size), calendar: cal)
                .days.flatMap { $0.events.map(\.id) }
        }
        let medium = shown(WidgetSize(w: 8, h: 4)), large = shown(WidgetSize(w: 8, h: 8)), huge = shown(WidgetSize(w: 8, h: 12))
        #expect(medium.first == "e0")
        #expect(medium.count >= 2 && large.count > medium.count && huge.count > large.count)
        // Days stay whole: a busy day isn't cut in the middle.
        let busy = (0..<9).map { event("b\($0)", 1, 8 + Double($0), 9 + Double($0)) }
        let a = CalendarAgenda(events: busy + [event("next", 2, 9, 10)], now: now, days: 1, atLeast: 3, calendar: cal)
        #expect(a.days.map(\.events.count) == [9])
        #expect(a.later?.id == "next")
    }

    @Test func meetingLinksAreFoundInAnyField() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Join: https://meet.google.com/abc-defg-hij now"])?.host == "meet.google.com")
        #expect(MeetingLink.find(in: ["https://us02web.zoom.us/j/8812?pwd=x"])?.host == "us02web.zoom.us")
        #expect(MeetingLink.find(in: ["https://example.com/agenda", "no link"]) == nil)
    }

    @Test func calendarAccessStates() {
        #expect(EventAccess(.fullAccess) == .granted)
        #expect(EventAccess(.notDetermined) == .notAsked)
        #expect(EventAccess(.denied) == .denied)
        #expect(EventAccess(.writeOnly) == .denied)
    }
}

@Suite struct SystemWidgetTests {
    @Test func helpersCountTowardTheirApp() {
        #expect(SystemFormat.appBundle(of: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)")
                == "/Applications/Google Chrome.app")
        #expect(SystemFormat.appBundle(of: "/usr/libexec/trustd") == nil)
    }

    @Test func busiestAppsAreRankedByShareOfTheMac() {
        let ranked = TopApps.rank(previous: ["/A.app": 10, "/B.app": 5, "/C.app": 1, "/Idle.app": 3],
                                  current: ["/A.app": 12, "/B.app": 9, "/C.app": 1.001, "/Idle.app": 3, "/New.app": 4],
                                  interval: 2, cores: 8)
        #expect(ranked.map(\.path) == ["/B.app", "/A.app"])
        #expect(abs(ranked[0].cpu - 0.25) < 0.0001)  // 4 s of CPU over 2 s on 8 cores
        #expect(TopApps.rank(previous: [:], current: ["/A.app": 1], interval: 0, cores: 8).isEmpty)
    }

    @Test func batteryLines() {
        #expect(BatteryState(percent: 60, charging: false, onPower: false, minutesLeft: 125).line == "2:05 left")
        #expect(BatteryState(percent: 60, charging: true, onPower: true, minutesLeft: 40).line == "Full in 0:40")
        #expect(BatteryState(percent: 100, charging: false, onPower: true, minutesLeft: nil).line == "Charged")
        #expect(BatteryState(percent: 60, charging: false, onPower: false, minutesLeft: nil).line == "Estimating…")
    }

    @Test func pressureAndFormatting() {
        #expect(MemoryPressure(level: 1) == .normal)
        #expect(MemoryPressure(level: 2) == .warning)
        #expect(MemoryPressure(level: 4) == .critical)
        #expect(SystemFormat.rate(200) == "0 KB/s")
        #expect(SystemFormat.percent(0.456) == "46%")
        #expect(SystemFormat.duration(minutes: 65) == "1:05")
    }

    @Test func historyKeepsTheLastTwoMinutes() {
        var history: [Double] = []
        for i in 0..<100 { history = SystemSnapshot.appending(Double(i), to: history) }
        #expect(history.count == SystemSnapshot.historyLength)
        #expect(history.last == 99)
    }
}

@Suite struct NowPlayingTests {
    @Test func spotifyWebSaysWhatIsPlaying() {
        let t = WebMedia.parse(url: "https://open.spotify.com/playlist/37i9", title: "Blinding Lights • The Weeknd", browser: "Chrome")
        #expect(t?.title == "Blinding Lights")
        #expect(t?.artist == "The Weeknd")
        #expect(t?.isPlaying == true)
        #expect(t?.source == .web(.spotify, browser: "Chrome"))
        // Paused: the tab goes back to the site's own title.
        let paused = WebMedia.parse(url: "https://open.spotify.com/", title: "Spotify – Web Player: Music for everyone", browser: "Chrome")
        #expect(paused?.isPlaying == false)
        #expect(paused?.title == "")
    }

    @Test func otherWebPlayers() {
        let yt = WebMedia.parse(url: "https://www.youtube.com/watch?v=abc", title: "(3) Lo-fi beats to study to - YouTube", browser: "Safari")
        #expect(yt?.title == "Lo-fi beats to study to")
        #expect(yt?.isPlaying == nil)
        #expect(WebMedia.parse(url: "https://www.youtube.com/", title: "YouTube", browser: "Chrome") == nil)
        let sc = WebMedia.parse(url: "https://soundcloud.com/x/y", title: "▶ Ocean Eyes by Billie Eilish", browser: "Chrome")
        #expect(sc?.title == "Ocean Eyes")
        #expect(sc?.artist == "Billie Eilish")
        #expect(WebMedia.parse(url: "https://soundcloud.com/x/y", title: "Ocean Eyes by Billie Eilish", browser: "Chrome") == nil)
        #expect(WebMedia.parse(url: "https://example.com", title: "A • B", browser: "Chrome") == nil)
    }

    @Test func playingBeatsPausedAndAppsBeatTabs() {
        let pausedApp = MediaTrack(source: .music, title: "A", artist: "", isPlaying: false)
        let web = MediaTrack(source: .web(.spotify, browser: "Chrome"), title: "B", artist: "", isPlaying: true)
        let unknown = MediaTrack(source: .web(.youTube, browser: "Chrome"), title: "C", artist: "")
        let playingApp = MediaTrack(source: .spotify, title: "D", artist: "", isPlaying: true)
        #expect(MediaPicker.pick([pausedApp, unknown, web])?.title == "B")
        #expect(MediaPicker.pick([web, playingApp])?.title == "D")
        #expect(MediaPicker.pick([unknown, pausedApp])?.title == "A")
        #expect(MediaPicker.pick([]) == nil)
    }

    @Test func positionMovesOnWhilePlaying() {
        let start = Date()
        var t = MediaTrack(source: .spotify, title: "A", artist: "", isPlaying: true, position: 10, duration: 100, readAt: start)
        #expect(t.position(at: start.addingTimeInterval(5)) == 15)
        #expect(t.position(at: start.addingTimeInterval(500)) == 100)
        t.isPlaying = false
        #expect(t.position(at: start.addingTimeInterval(5)) == 10)
    }
}

@Suite struct ClockAndPomodoroTests {
    @Test func everyFourthBreakIsLong() {
        #expect(PomodoroPlan.next(after: .focus, done: 1) == .rest)
        #expect(PomodoroPlan.next(after: .focus, done: 4) == .longRest)
        #expect(PomodoroPlan.next(after: .focus, done: 8) == .longRest)
        #expect(PomodoroPlan.next(after: .rest, done: 3) == .idle)
        #expect(PomodoroPlan.next(after: .longRest, done: 4) == .idle)
        #expect(PomodoroPlan.minutes(for: .longRest, focus: 25, rest: 5, longRest: 15) == 15)
        #expect(PomodoroContent.clock(59.2) == "01:00")
    }

    @Test func zonesAndHands() {
        let utc = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 3 * 3600 + 15 * 60)  // 03:15:00 UTC
        let hands = ClockZone.hands(date, in: utc)
        #expect(hands.hour == 97.5)
        #expect(hands.minute == 90)
        #expect(ClockZone.offset(of: TimeZone(identifier: "Asia/Kolkata")!, at: date, from: utc) == "+5h 30m")
        #expect(ClockZone.offset(of: utc, at: date, from: utc) == "Same time")
        #expect(ClockZone.title(id: "America/New_York", label: "") == "New York")
        #expect(ClockZone.title(id: "", label: "") == nil)
        #expect(ClockZone.title(id: "Nowhere/Fake", label: "") == nil)
        #expect(ClockZone.title(id: "", label: "Home") == "Home")
    }
}

@Suite struct ListAndGamesTests {
    @Test func dueDatesReadNaturally() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12))!
        #expect(DueText.describe(nil, now: now).urgency == .none)
        #expect(DueText.describe(now.addingTimeInterval(-86_400 * 3), hasTime: false, now: now).text == "Overdue · 3 days")
        #expect(DueText.describe(now.addingTimeInterval(-3600), now: now).urgency == .overdue)
        #expect(DueText.describe(now.addingTimeInterval(3600), now: now).text.hasPrefix("Today"))
        #expect(DueText.describe(cal.startOfDay(for: now), hasTime: false, now: now).text == "Today")
        #expect(DueText.describe(now.addingTimeInterval(86_400), hasTime: false, now: now).text == "Tomorrow")
    }

    @Test func todosKeepOpenFirst() {
        let a = TodoItem(title: "a", done: true), b = TodoItem(title: "b"), c = TodoItem(title: "c")
        #expect(TodoList.ordered([a, b, c], hideDone: false).map(\.title) == ["b", "c", "a"])
        #expect(TodoList.ordered([a, b, c], hideDone: true).map(\.title) == ["b", "c"])
        #expect(TodoList.decode(TodoList.encode([a, b])) == [a, b])
        #expect(TodoList.decode(nil).isEmpty)
    }

    @Test func lastPlayedGameComesFirst() {
        let a = AppEntry(path: "/A.app", name: "Alpha", category: "Games")
        let b = AppEntry(path: "/B.app", name: "Beta", category: "Games")
        let c = AppEntry(path: "/C.app", name: "Charlie", category: "Games")
        let played = ["/C.app": Date(), "/B.app": Date().addingTimeInterval(-100)]
        #expect(GameDetector.ordered([a, b, c], played: played).map(\.name) == ["Charlie", "Beta", "Alpha"])
    }
}

@Suite struct MailAndTabsTests {
    @Test func readsMailScriptOutput() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let out = "A\tGmail\timap.gmail.com\t12\nA\tiCloud\tp01-imap.mail.me.com\t2\n" +
            "M\tGmail\t60\t<a@x>\tNoa Levi <noa@x.com>\tHello\tthere\n" +
            "M\tiCloud\t10\tb@y\tdana@y.com\t\n"
        let s = MailRead.parse(out, now: now)
        #expect(s.unread == 14)
        #expect(s.accounts.map(\.isGmail) == [true, false])
        #expect(s.messages.map(\.account) == ["iCloud", "Gmail"])  // newest first
        #expect(s.messages[1].subject == "Hello\tthere")
        #expect(s.messages[1].senderName == "Noa Levi")
        #expect(s.messages[0].senderName == "dana@y.com")
        #expect(s.messages[1].url?.absoluteString == "message://%3Ca@x%3E")
        let gmail = s.filtered(gmailOnly: true)
        #expect(gmail.unread == 12 && gmail.messages.count == 1 && gmail.isGmail)
        #expect(s.filtered(gmailOnly: false).unread == 14)
        #expect(MailRead.parse("").unread == 0)
    }

    @Test func noGmailAccountShowsEverything() {
        let s = MailSnapshot(source: .mailApp, accounts: [MailAccount(name: "Work", server: "outlook.office365.com", unread: 4)])
        #expect(s.filtered(gmailOnly: true).unread == 4)
        #expect(!s.isGmail)
    }

    @Test func gmailTabTitles() {
        let inbox = "https://mail.google.com/mail/u/0/#inbox"
        #expect(MailRead.gmailUnread(url: inbox, title: "Inbox (12) - me@gmail.com - Gmail") == 12)
        #expect(MailRead.gmailUnread(url: inbox, title: "Inbox (1,204) - me@gmail.com - Gmail") == 1204)
        #expect(MailRead.gmailUnread(url: inbox, title: "Inbox - me@gmail.com - Gmail") == 0)
        #expect(MailRead.gmailUnread(url: "https://mail.google.com/mail/u/0/", title: "דואר נכנס (3) - me@gmail.com - Gmail") == 3)
        #expect(MailRead.gmailUnread(url: "https://mail.google.com/mail/u/0/#sent", title: "Sent Mail - me@gmail.com - Gmail") == nil)
        #expect(MailRead.gmailUnread(url: "https://example.com/#inbox", title: "Inbox (2) - Gmail") == nil)
    }

    @Test func mailAges() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(MailRead.age(now.addingTimeInterval(-30), now: now) == "now")
        #expect(MailRead.age(now.addingTimeInterval(-300), now: now) == "5m")
        #expect(MailRead.age(now.addingTimeInterval(-7200), now: now) == "2h")
    }

    @Test func browserTabsRoundTrip() {
        let out = "W\nhttps://github.com/\nchrome://newtab/\nhttps://mail.google.com/mail/u/0/#inbox\nW\nabout:blank\nW\nfile:///Users/me/a.pdf\n"
        let windows = BrowserTabs.parse(out, browser: "com.google.Chrome")
        #expect(windows.count == 2)  // the window with only about:blank is dropped
        #expect(windows[0].urls.map(\.absoluteString) == ["https://github.com/", "https://mail.google.com/mail/u/0/#inbox"])
        let open: Set<String> = [BrowserTabs.key(URL(string: "https://github.com")!)]
        let plan = BrowserTabs.plan(saved: windows, open: open)
        #expect(plan.count == 2 && plan[0].urls.count == 1)
        #expect(BrowserTabs.plan(saved: windows, open: Set(windows.flatMap(\.urls).map(BrowserTabs.key))).isEmpty)
        // A tab saved twice opens once.
        #expect(BrowserTabs.plan(saved: [windows[0], windows[0]], open: []).count == 1)
        #expect(BrowserTabs.quoted("a\"b\\c") == "\"a\\\"b\\\\c\"")
        let script = BrowserTabs.openScript(windows[0], safari: false)
        #expect(script.contains("make new window") && script.contains("make new tab at end of tabs of w"))
        #expect(BrowserTabs.openScript(windows[0], safari: true).contains("make new document"))
    }

    @Test func oldWorkspacesStillLoad() throws {
        let json = #"[{"name":"Dev","apps":["com.apple.dt.Xcode"]}]"#
        let ws = try JSONDecoder().decode([Workspace].self, from: Data(json.utf8))
        #expect(ws[0].tabs.isEmpty)
        var copy = ws[0]
        copy.tabs = [BrowserWindowTabs(browser: "com.google.Chrome", urls: [URL(string: "https://a.com")!])]
        let back = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(copy))
        #expect(back.tabs == copy.tabs)
    }
}

/// The AppleScripts compile against the real apps' dictionaries (compiling sends no events).
@Suite struct ScriptCompileTests {
    private func compiles(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return "no script" }
        return script.compileAndReturnError(&error) ? nil : (error?[NSAppleScript.errorMessage] as? String ?? "error")
    }

    private func installed(_ id: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }

    @Test func mailScriptCompiles() {
        guard installed("com.apple.mail") else { return }
        #expect(compiles(MailScript.read) == nil)
    }

    @Test func tabScriptsCompile() {
        let window = BrowserWindowTabs(browser: "", urls: [URL(string: "https://a.com")!, URL(string: "https://b.com/?q=\"x\"")!])
        for browser in BrowserTabs.supported where installed(browser.id) {
            var w = window; w.browser = browser.id
            #expect(compiles(BrowserTabs.readScript(browser)) == nil, "\(browser.name) read")
            #expect(compiles(BrowserTabs.openScript(w, safari: browser.safari)) == nil, "\(browser.name) open")
        }
    }
}
