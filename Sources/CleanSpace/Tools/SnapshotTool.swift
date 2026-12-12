import AppKit
import SwiftUI

/// Renders Styles to PNG files without touching the user's setup, so the look
/// can be reviewed (and compared between builds) without screenshots.
///
///     CleanSpace --snapshot [--out DIR] [--styles minimal,focus] [--sizes 1440x900,1728x1117]
///                           [--from-user] [--picker] [--wait SECONDS]
///
/// Each style × size becomes `<style>-<W>x<H>.png`, plus `contact-sheet.png`.
/// Data lives in a throwaway folder; `--from-user` starts from a copy of the
/// user's layouts and styles (read-only) to reproduce what they see.
/// Nothing is written to the user's defaults and no system setting is changed.
/// Blur materials can't be captured offscreen, so they render as flat gray.
@MainActor
enum SnapshotTool {
    struct Options {
        var out = URL(fileURLWithPath: "build/snapshots", isDirectory: true)
        var styles: [String]? = nil
        var sizes: [CGSize] = [CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117), CGSize(width: 2560, height: 1440)]
        var fromUser = false
        var picker = false
        /// Every step of the first-run setup, and three suggested desktops, from this Mac's real usage.
        var setup = false
        /// The README's pictures: built-in styles with the starter photos, sample content and Apple's apps only.
        var readme = false
        /// Render the home screens in edit mode (handles, dots).
        var editing = false
        var wait: TimeInterval = 1.5
        /// A folder of photos: imports them into a throwaway library and renders
        /// the gallery plus a home screen on the first photo.
        var photos: URL? = nil
        /// With --photos: also render every photo as a full screen (slow).
        var colorSheet = false
        /// With --photos: lay each style's widgets out around every photo (slow).
        var layoutSheet = false
        /// Gmail, Tasks and a clock at stretched sizes.
        var widgetSizes = false
    }

    static func run(_ args: [String]) -> Int32 {
        guard let options = parse(args) else {
            print("usage: CleanSpace --snapshot [--out DIR] [--styles a,b] [--sizes WxH,...] [--from-user] [--picker] [--wait S]")
            return 2
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        try? FileManager.default.createDirectory(at: options.out, withIntermediateDirectories: true)
        var sheet: [(String, NSBitmapImageRep)] = []
        var failures = 0

        if let folder = options.photos {
            failures += renderPhotos(folder, options: options)
        }

        for size in options.sizes where options.photos == nil || options.styles != nil {
            let state = freshState(fromUser: options.fromUser)
            let ids = options.styles ?? state.styles.styles.map(\.id)
            for id in ids {
                guard state.styles.style(id) != nil else {
                    print("unknown style: \(id)"); failures += 1; continue
                }
                state.applyStyle(id, animated: false)
                state.home.isEditing = options.editing
                let style = state.styles.active
                let scene = SnapshotScene(style: style, size: size).injecting(state)
                guard let rep = render(scene, size: size, wait: options.wait) else {
                    print("render failed: \(id) \(Int(size.width))x\(Int(size.height))"); failures += 1; continue
                }
                let name = "\(id)-\(Int(size.width))x\(Int(size.height))"
                write(rep, to: options.out.appendingPathComponent(name + ".png"))
                if size == options.sizes[0] { sheet.append((style.name, rep)) }
                print("✓ \(name)  \(report(state: state, size: size))")
            }
            if options.readme && size == options.sizes[0] { renderReadme(state, size: size, out: options.out) }
            if options.setup && size == options.sizes[0] { renderSetup(state, size: size, out: options.out) }
            if options.picker && size == options.sizes[0] {
                let strip = StyleList(choose: { _ in }, edit: {}, close: {}).injecting(state)
                let host = NSHostingView(rootView: strip)
                let fitting = host.fittingSize
                if let rep = render(strip, size: fitting, wait: 0.3) {
                    write(rep, to: options.out.appendingPathComponent("picker.png"))
                    print("✓ picker")
                }
                // All apps: the overview, a long folder and a search.
                state.catalog.load(AppCatalog.scan())
                for (name, folder, query) in [("apps", nil, ""), ("apps-folder", "Utilities", ""), ("apps-search", nil, "no")] as [(String, String?, String)] {
                    let model = AppDrawerModel()
                    model.folder = folder
                    model.query = query
                    let view = AppDrawerView(model: model, close: {}).injecting(state)
                    if let rep = render(view, size: NSHostingView(rootView: view).fittingSize, wait: 0.6) {
                        write(rep, to: options.out.appendingPathComponent("\(name).png"))
                        print("✓ \(name)")
                    }
                }
                // Command bar: empty (suggestions) and with a query, over the active wallpaper.
                for (name, query) in [("command", ""), ("command-search", "sp"), ("command-files", "roadmap")] {
                    let model = CommandBarModel()
                    model.sources = CommandSources(apps: AppCatalog.scan(), styles: state.styles.styles,
                                                   activeStyleID: state.styles.activeID,
                                                   suggested: state.dock.pinnedItems.map(\.path))
                    model.query = query
                    RunLoop.main.run(until: Date().addingTimeInterval(query.isEmpty ? 0 : 1.5))  // Spotlight
                    let style = state.styles.active
                    let panel = CGSize(width: CommandBarView.width, height: model.preferredHeight)
                    let view = ZStack {
                        WallpaperView(style: style, cached: false)
                        Color.black.opacity(0.25)   // stands in for the blur the real panel has
                        CommandBarView(model: model, run: { _ in }, close: {})
                            .frame(width: panel.width, height: panel.height)
                    }.injecting(state)
                    if let rep = render(view, size: CGSize(width: panel.width + 120, height: panel.height + 120), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("\(name).png"))
                        print("✓ \(name)")
                    }
                }
                // Weather widget: every size, both units, and its loading and failure states.
                do {
                    let report = WeatherReport.sample()
                    let card = { (size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: .weather, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 16) {
                                card(.small, AnyView(WeatherContent(report: report, size: .small, locationHint: {})))
                                card(.small, AnyView(WeatherFailureView(failure: .offline, retry: {}, useLocation: {})))
                            }
                            VStack(alignment: .leading, spacing: 16) {
                                card(.medium, AnyView(WeatherContent(report: report, size: .medium)))
                                card(.medium, AnyView(WeatherContent(report: report, size: .medium).redacted(reason: .placeholder)))
                                card(.medium, AnyView(WeatherFailureView(failure: .noLocation, retry: {}, useLocation: {})))
                            }
                            card(.large, AnyView(WeatherContent(report: report, size: .large)))
                            card(.large, AnyView(WeatherContent(report: .sample(fahrenheit: true, place: "New York"), size: .large, stale: true)))
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1500, height: 620), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("weather.png"))
                        print("✓ weather")
                    }
                }
                // Calendar widget: every size, month grid, and its access, loading and free-day states.
                do {
                    let agenda = CalendarAgenda.sample()
                    // One all-day event per day: day headers eat room, so the list must stop where it fits.
                    let startOfToday = Calendar.current.startOfDay(for: Date())
                    let holidays = CalendarAgenda(events: (0..<4).map { day in
                        let start = startOfToday.addingTimeInterval(Double(day) * 86_400)
                        return EventRow(id: "h\(day)", title: "Hanukkah (Day \(day + 4))", start: start,
                                        end: start.addingTimeInterval(86_400), allDay: true, color: .purple)
                    }, now: Date(), days: 7)
                    let free = CalendarAgenda(events: [EventRow(id: "x", title: "Team offsite", start: Date().addingTimeInterval(86_400 * 4),
                                                                end: Date().addingTimeInterval(86_400 * 4 + 3600), allDay: false, color: .orange)],
                                              now: Date(), days: 3)
                    let card = { (size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: .calendar, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 16) {
                                card(.small, AnyView(CalendarContent(state: .agenda(agenda), size: .small)))
                                card(.small, AnyView(CalendarContent(state: .agenda(free), size: .small)))
                                card(.small, AnyView(CalendarContent(state: .needsAccess, size: .small)))
                            }
                            VStack(alignment: .leading, spacing: 16) {
                                card(.medium, AnyView(CalendarContent(state: .agenda(agenda), size: .medium)))
                                card(.medium, AnyView(CalendarContent(state: .agenda(agenda), size: .medium, showMonth: true)))
                                card(.medium, AnyView(CalendarContent(state: .denied, size: .medium)))
                            }
                            card(.large, AnyView(CalendarContent(state: .agenda(agenda), size: .large, showMonth: true, showGoogleHint: true)))
                            VStack(alignment: .leading, spacing: 16) {
                                card(.large, AnyView(CalendarContent(state: .agenda(free), size: .large, showGoogleHint: true)))
                                card(.medium, AnyView(CalendarContent(state: .agenda(holidays), size: .medium)))
                            }
                            card(.tall, AnyView(CalendarContent(state: .loading, size: .tall)))
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1780, height: 800), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("calendar.png"))
                        print("✓ calendar")
                    }
                }
                // System widget: every size, a desktop Mac without a battery, and memory pressure.
                do {
                    let mac = SystemSnapshot.sample()
                    let desktop = SystemSnapshot.sample(battery: false, pressure: .warning)
                    let card = { (size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: .system, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 16) {
                                card(.small, AnyView(SystemContent(snapshot: mac, size: .small)))
                                card(.small, AnyView(SystemContent(snapshot: desktop, size: .small)))
                            }
                            VStack(alignment: .leading, spacing: 16) {
                                card(.medium, AnyView(SystemContent(snapshot: mac, size: .medium)))
                                card(.medium, AnyView(SystemContent(snapshot: desktop, size: .medium)))
                            }
                            card(.tall, AnyView(SystemContent(snapshot: mac, size: .tall)))
                            card(.large, AnyView(SystemContent(snapshot: mac, size: .large)))
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1500, height: 600), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("system.png"))
                        print("✓ system")
                    }
                }
                // Now Playing: album art in every size, a web player without art, paused, and idle.
                do {
                    let cover = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
                        NSGradient(colors: [NSColor(red: 0.95, green: 0.35, blue: 0.55, alpha: 1),
                                            NSColor(red: 0.35, green: 0.2, blue: 0.75, alpha: 1)])?.draw(in: rect, angle: -60)
                        NSColor(white: 1, alpha: 0.85).setFill()
                        NSBezierPath(ovalIn: rect.insetBy(dx: 105, dy: 105)).fill()
                        return true
                    }
                    let pink = Color(red: 0.65, green: 0.27, blue: 0.65)
                    let web = MediaTrack(source: .web(.spotify, browser: "Chrome"), title: "Blinding Lights", artist: "The Weeknd", isPlaying: true)
                    let card = { (size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: .nowPlaying, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 16) {
                                card(.small, AnyView(NowPlayingContent(track: .sample(), size: .small, artwork: cover, color: pink)))
                                card(.small, AnyView(NowPlayingIdle(size: .small)))
                            }
                            VStack(alignment: .leading, spacing: 16) {
                                card(.medium, AnyView(NowPlayingContent(track: .sample(playing: false), size: .medium, artwork: cover, color: pink)))
                                card(.medium, AnyView(NowPlayingContent(track: web, size: .medium)))
                            }
                            card(.large, AnyView(NowPlayingContent(track: .sample(), size: .large, artwork: cover, color: pink)))
                            card(.large, AnyView(NowPlayingIdle(size: .large)))
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1640, height: 600), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("nowplaying.png"))
                        print("✓ nowplaying")
                    }
                }
                // Gmail: every size, a Gmail tab in the browser (count only), several accounts, inbox zero, closed.
                do {
                    let mail = MailSnapshot.sample()
                    var multi = mail
                    multi.accounts.append(MailAccount(name: "Work", server: "imap.gmail.com", unread: 3))
                    let tab = MailSnapshot(source: .browser("Chrome"), accounts: [MailAccount(name: "Gmail", server: "gmail", unread: 27)])
                    let zero = MailSnapshot(source: .mailApp, accounts: [MailAccount(name: "Gmail", server: "imap.gmail.com", unread: 0)])
                    let card = { (size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: .mail, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .top, spacing: 16) {
                                card(.small, AnyView(MailContent(snapshot: mail, size: .small)))
                                card(.medium, AnyView(MailContent(snapshot: multi, size: .medium, variant: .tiles)))
                                card(.medium, AnyView(MailContent(snapshot: mail, size: .medium, variant: .count)))
                                card(.medium, AnyView(MailContent(snapshot: mail, size: .medium, variant: .list)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.large, AnyView(MailContent(snapshot: mail, size: .large, variant: .tiles)))
                                card(.large, AnyView(MailContent(snapshot: mail, size: .large, variant: .count)))
                                card(.large, AnyView(MailContent(snapshot: mail, size: .large, variant: .list)))
                                VStack(spacing: 16) {
                                    card(.small, AnyView(MailClosed(size: .small)))
                                    card(.small, AnyView(MailContent(snapshot: zero, size: .small)))
                                }
                                card(.tall, AnyView(MailContent(snapshot: tab, size: .tall)))
                            }
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1760, height: 640), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("mail.png"))
                        print("✓ mail")
                    }
                }
                // The Settings window, a few panes.
                for pane in [SettingsPane.general, .account, .styles, .dock] {
                    SettingsRouter.shared.pane = pane
                    let view = SettingsView().injecting(state).background(Color(nsColor: .windowBackgroundColor))
                    if let rep = render(view, size: CGSize(width: 780, height: 620), wait: 0.8) {
                        write(rep, to: options.out.appendingPathComponent("settings-\(pane.rawValue).png"))
                        print("✓ settings-\(pane.rawValue)")
                    }
                }
                // Automatic switching, with rules filled in.
                SettingsRouter.shared.pane = .styles
                state.autoSwitch.rules = AutoSwitchRules(isOn: true, times: [.init(minute: 540, styleID: "work"), .init(minute: 1080, styleID: "media")],
                                                         displayStyleID: "work")
                if let rep = render(SettingsView().injecting(state).background(Color(nsColor: .windowBackgroundColor)),
                                    size: CGSize(width: 780, height: 1280), wait: 0.8) {
                    write(rep, to: options.out.appendingPathComponent("settings-auto-switch.png"))
                    print("✓ settings-auto-switch")
                }
                state.autoSwitch.rules = AutoSwitchRules()
                SettingsRouter.shared.pane = .general
                // Google's widgets drawn like the official ones, on a light and a dark desktop.
                for brand in AppBrand.allCases { _ = AppLogoStore.shared.image(brand) }
                for styleID in ["work", "focus"] {
                    let before = state.styles.activeID
                    state.applyStyle(styleID, animated: false)
                    let now = Date()
                    let card = { (kind: WidgetKind, size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: kind, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    var gmail = MailSnapshot.sample(now: now)
                    gmail.source = .gmailAPI("me@gmail.com")
                    let previews = ["Here are the notes from today's review, the main points are", "All checks have passed for commit 5869e9f",
                                    "Are we still on for Friday? I booked the place on", "Your membership renews on January 12. No action",
                                    "Fresh picks based on what you played this week", "I uploaded everything to the shared album, take"]
                    for i in gmail.messages.indices where i < previews.count { gmail.messages[i].preview = previews[i] }
                    let day: Double = 86_400
                    func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
                    let tasks = [GoogleTask(id: "1", title: "Send the invoice to Dana", status: "needsAction", due: iso(now)),
                                 GoogleTask(id: "2", title: "Renew the car licence", status: "needsAction", due: iso(now.addingTimeInterval(4 * day))),
                                 GoogleTask(id: "3", title: "Call the bank", status: "needsAction", due: iso(now.addingTimeInterval(-2 * day))),
                                 GoogleTask(id: "4", title: "Buy a birthday gift", status: "needsAction"),
                                 GoogleTask(id: "5", title: "Book flights", status: "needsAction"),
                                 GoogleTask(id: "6", title: "Read chapter 4", status: "needsAction")]
                    let agenda = CalendarAgenda.sample(now: now)
                    func driveFile(_ id: String, _ name: String, _ mime: String, _ ago: Double) -> DriveFile {
                        DriveFile(id: id, name: name, mimeType: mime, modifiedTime: iso(now.addingTimeInterval(-ago)))
                    }
                    let drive = DriveSnapshot(files: [
                        driveFile("1", "Quarterly report", "application/vnd.google-apps.document", 3600 * 3),
                        driveFile("2", "Budget 2027", "application/vnd.google-apps.spreadsheet", day),
                        driveFile("3", "Launch deck", "application/vnd.google-apps.presentation", 2 * day),
                        driveFile("4", "Car licence.pdf", "application/pdf", 5 * day)],
                        storage: DriveStorage(used: 573_000_000_000, limit: 2_200_000_000_000))
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: state.styles.active, cached: false)
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .top, spacing: 16) {
                                card(.mail, .medium, AnyView(GmailNative(snapshot: gmail, size: .medium, now: now)))
                                card(.tasks, .medium, AnyView(GoogleTasksNative(tasks: tasks, size: .medium)))
                                card(.calendar, .medium, AnyView(CalendarNative(agenda: agenda, size: .medium, now: now)))
                                card(.mail, .small, AnyView(GmailNative(snapshot: gmail, size: .small, now: now)))
                                card(.calendar, .small, AnyView(CalendarNative(agenda: agenda, size: .small, now: now)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.mail, .large, AnyView(GmailNative(snapshot: gmail, size: .large, now: now)))
                                card(.tasks, .tall, AnyView(GoogleTasksNative(tasks: tasks, size: .tall)))
                                card(.calendar, .large, AnyView(CalendarNative(agenda: agenda, size: .large, now: now)))
                                card(.calendar, .tall, AnyView(CalendarNative(agenda: agenda, size: .tall, now: now)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.drive, .medium, AnyView(DriveNative(snapshot: drive, size: .medium, now: now)))
                                card(.drive, .large, AnyView(DriveNative(snapshot: drive, size: .large, now: now)))
                                card(.drive, .small, AnyView(DriveNative(snapshot: drive, size: .small, now: now)))
                                card(.keep, .medium, AnyView(VStack(alignment: .leading, spacing: 8) {
                                    GoogleHeader(title: "Keep", pill: ("plus", "New note", {})) { AppLogo(brand: .googleKeep, size: 20) }
                                    KeepNative(notes: KeepNative.sample, size: .medium)
                                }))
                                card(.clock, .small, AnyView(ClockNative(date: now, zone: .current, title: nil, size: .small,
                                                                         face: AnyView(ClockContent(date: now, size: .small)))))
                                card(.clock, .small, AnyView(ClockNative(date: now, zone: .current, title: "Tel Aviv", size: .small,
                                                                         face: AnyView(ClockContent(date: now, size: .small, face: .analog)))))
                                card(.clock, .medium, AnyView(ClockNative(date: now, zone: TimeZone(identifier: "America/New_York")!,
                                                                          title: "New York", size: .medium,
                                                                          face: AnyView(ClockContent(date: now, size: .medium, face: .analog,
                                                                                                     zone: TimeZone(identifier: "America/New_York")!,
                                                                                                     use24h: false)))))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                let cover = Self.sampleCover()
                                let ytm = MediaTrack(source: .web(.youTubeMusic, browser: "Chrome"), title: "Blinding Lights",
                                                     artist: "The Weeknd", isPlaying: false, position: 60, duration: 200)
                                card(.nowPlaying, .medium, AnyView(MediaNativeIdle(size: .medium)))
                                card(.nowPlaying, .medium, AnyView(MediaNative(track: .sample(), size: .medium, artwork: cover,
                                                                               color: Color(hex: "#7B3FA0"))))
                                card(.nowPlaying, .large, AnyView(MediaNative(track: .sample(), size: .large, artwork: cover,
                                                                              color: Color(hex: "#7B3FA0"))))
                                card(.nowPlaying, .small, AnyView(MediaNative(track: ytm, size: .small)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                let wx = WeatherReport.sample(place: "Tel Aviv", now: now)
                                let rem = [
                                    ReminderRow(id: "1", title: "Call the dentist", due: now.addingTimeInterval(-3 * 3600), color: .orange),
                                    ReminderRow(id: "2", title: "Pick up the dry cleaning", due: now.addingTimeInterval(4 * 3600), color: .orange),
                                    ReminderRow(id: "3", title: "Pay the electricity bill", due: now.addingTimeInterval(day), hasTime: false, color: .blue),
                                    ReminderRow(id: "4", title: "Water the plants", due: nil, color: .blue),
                                    ReminderRow(id: "5", title: "Book a table for Friday", due: nil, color: .purple)]
                                card(.weather, .small, AnyView(WeatherNative(report: wx, size: .small, now: now, useLocation: {})))
                                card(.weather, .medium, AnyView(WeatherNative(report: wx, size: .medium, now: now, useLocation: {})))
                                card(.weather, .large, AnyView(WeatherNative(report: wx, size: .large, now: now)))
                                card(.weather, .tall, AnyView(WeatherNative(report: wx, size: .tall, now: now)))
                                card(.reminders, .small, AnyView(RemindersNative(reminders: rem, size: .small, now: now)))
                                card(.reminders, .medium, AnyView(RemindersNative(reminders: rem, size: .medium, now: now)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.tasks, .small, AnyView(VStack(alignment: .leading) {
                                    StateHeader(brand: .googleTasks, title: "Tasks", symbol: "checkmark.circle")
                                    M3EmptyState(symbol: "person.crop.circle.badge.plus", title: "Sign in", actionTitle: "Sign In", action: {})
                                }))
                                card(.drive, .medium, AnyView(VStack(alignment: .leading) {
                                    StateHeader(brand: .googleDrive, title: "Drive", symbol: "externaldrive")
                                    M3EmptyState(symbol: "wifi.exclamationmark", title: "The Internet connection appears to be offline.", actionTitle: "Retry", action: {})
                                }))
                                card(.mail, .medium, AnyView(MailClosed(size: .medium)))
                                card(.keep, .medium, AnyView(VStack(alignment: .leading, spacing: 8) {
                                    GoogleHeader(title: "Keep", pill: ("plus", "New note", {})) { AppLogo(brand: .googleKeep, size: 20) }
                                    M3EmptyState(symbol: "exclamationmark.triangle", title: "Google only lets Workspace organizations read Keep notes through its API", actionTitle: "Open Keep", action: {})
                                }))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                let todos = [TodoItem(title: "Send the deck to Noa"), TodoItem(title: "Order a new charger"),
                                             TodoItem(title: "Plan the weekend"), TodoItem(title: "Renew the domain", done: true)]
                                let home = FileManager.default.homeDirectoryForCurrentUser
                                let files = [("Downloads", "Invoice 2026-12.pdf", 1800.0), ("Downloads", "Screenshot 2026-12-09.png", 7200),
                                             ("Desktop", "Notes from the meeting.txt", day), ("Downloads", "Photos.zip", 2 * day)]
                                    .map { FileItem(url: home.appendingPathComponent($0.0).appendingPathComponent($0.1), date: now.addingTimeInterval(-$0.2)) }
                                let sys = SystemSnapshot.sample()
                                card(.notes, .small, AnyView(NoteNative(text: .constant("Wi-Fi at the studio: ask Dana"), size: .small)))
                                card(.inbox, .large, AnyView(InboxNative(items: files, now: now)))
                                card(.system, .small, AnyView(SystemNative(snapshot: sys, size: .small)))
                                card(.todo, .tall, AnyView(TodoNative(title: "To-Do", items: todos, size: .tall)))
                                card(.system, .large, AnyView(SystemNative(snapshot: sys, size: .large)))
                            }
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1760, height: 2660), wait: 3) {
                        write(rep, to: options.out.appendingPathComponent("google-\(styleID).png"))
                        print("✓ google-\(styleID)")
                    }
                    state.applyStyle(before, animated: false)
                }
                // Every widget in every style, one sheet per style: how each look carries the widgets' colors.
                let activeBefore = state.styles.activeID
                for style in state.styles.styles where style.isBuiltIn {
                    state.applyStyle(style.id, animated: false)
                    let now = Date()
                    let card = { (kind: WidgetKind, size: WidgetSize, content: AnyView) -> AnyView in
                        let metrics = CGSize(width: CGFloat(size.w) * HomeGridMetrics.stride - HomeGridMetrics.gap,
                                             height: CGFloat(size.h) * HomeGridMetrics.stride - HomeGridMetrics.gap)
                        return AnyView(WidgetCard(widget: WidgetInstance(kind: kind, col: 0, row: 0, size: size), size: metrics) { content })
                    }
                    let sheet = ZStack(alignment: .topLeading) {
                        WallpaperView(style: style, cached: false)
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .top, spacing: 16) {
                                card(.clock, .small, AnyView(ClockContent(date: now, size: .small)))
                                card(.clock, .small, AnyView(ClockContent(date: now, size: .small, face: .analog, seconds: true)))
                                card(.clock, .medium, AnyView(ClockContent(date: now, size: .medium, face: .analog,
                                                                           zone: TimeZone(identifier: "America/New_York")!,
                                                                           title: "New York", use24h: false, seconds: true)))
                                card(.weather, .small, AnyView(WeatherContent(report: .sample(), size: .small)))
                                card(.calendar, .small, AnyView(CalendarContent(state: .agenda(.sample(now: now)), size: .small, now: now)))
                                card(.system, .small, AnyView(SystemContent(snapshot: .sample(), size: .small)))
                                card(.mail, .small, AnyView(MailContent(snapshot: .sample(), size: .small)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.pomodoro, .small, AnyView(PomodoroContent(phase: .focus, remaining: 14 * 60 + 32, progress: 0.42,
                                                                                isRunning: true, sessions: 3, endDate: now.addingTimeInterval(872), size: .small)))
                                card(.pomodoro, .medium, AnyView(PomodoroContent(phase: .rest, remaining: 3 * 60 + 5, progress: 0.38,
                                                                                 isRunning: true, sessions: 4, goal: 6,
                                                                                 endDate: now.addingTimeInterval(185), size: .medium)))
                                card(.pomodoro, .large, AnyView(PomodoroContent(phase: .focus, remaining: 18 * 60, progress: 0.28,
                                                                                isRunning: true, sessions: 2, endDate: now.addingTimeInterval(1080), size: .large)))
                                card(.nowPlaying, .small, AnyView(NowPlayingContent(track: .sample(), size: .small)))
                                card(.pomodoro, .small, AnyView(PomodoroContent(phase: .idle, remaining: 25 * 60, progress: 0,
                                                                                isRunning: false, sessions: 0, size: .small)))
                            }
                            HStack(alignment: .top, spacing: 16) {
                                card(.notes, .medium, AnyView(NoteContent(text: .constant("Call the dentist\nBuy oat milk, coffee\nIdeas for the launch video"),
                                                                          size: .medium, handwritten: true)))
                                card(.todo, .medium, AnyView(TodoContent(title: "Today", items: [
                                    TodoItem(title: "Finish the widgets"), TodoItem(title: "Reply to Noa"),
                                    TodoItem(title: "Gym", done: true)])))
                                card(.reminders, .medium, AnyView(VStack(alignment: .leading, spacing: 9) {
                                    WidgetHeader(title: "Reminders", systemImage: "list.bullet.circle.fill")
                                    RemindersList(reminders: [
                                        ReminderRow(id: "1", title: "Pay rent", due: now.addingTimeInterval(-86_400 * 2), hasTime: false, color: .orange),
                                        ReminderRow(id: "2", title: "Pick up the package", due: now.addingTimeInterval(3600), color: .blue),
                                        ReminderRow(id: "3", title: "Book flights", due: nil, color: .purple)], now: now)
                                }))
                                card(.games, .medium, AnyView(GamesContent(games: Array(AppCatalog.scan().filter(GameDetector.isGame).prefix(6)),
                                                                           size: .medium)))
                            }
                        }
                        .padding(24)
                    }.injecting(state)
                    if let rep = render(sheet, size: CGSize(width: 1700, height: 920), wait: 0.4) {
                        write(rep, to: options.out.appendingPathComponent("widgets-\(style.id).png"))
                        print("✓ widgets-\(style.id)")
                    }
                }
                state.applyStyle(activeBefore, animated: false)
                // App menu strip beside the Dock: menu titles, then "File" opened inside the strip.
                let titles = ["File", "Edit", "View", "History", "Bookmarks", "Profiles", "Tab", "Window", "Help"]
                    .enumerated().map { AppMenuItem(id: $0.offset, title: $0.element, hasSubmenu: true) }
                let file: [AppMenuItem] = [
                    .init(id: 0, title: "New Tab", shortcut: "⌘T"), .init(id: 1, title: "New Window", shortcut: "⌘N"),
                    .init(id: 2, title: "New Incognito Window", shortcut: "⇧⌘N"), .init(id: 3, title: "Reopen Closed Tab", shortcut: "⇧⌘T"),
                    .init(id: 4, title: "Open File…", shortcut: "⌘O"), .init(id: 5, title: "Open Recent", hasSubmenu: true),
                    .init(id: 6, title: "Close Window", shortcut: "⇧⌘W"), .init(id: 7, title: "Close Tab", shortcut: "⌘W"),
                    .init(id: 8, title: "Save Page As…", shortcut: "⌘S"), .init(id: 9, title: "Share", enabled: false, hasSubmenu: true),
                    .init(id: 10, title: "Print…", shortcut: "⌘P"),
                ]
                let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Safari.app")
                for (name, model) in [("menustrip", AppMenuModel(preview: "Safari", icon: icon, topLevel: titles)),
                                      ("menustrip-file", AppMenuModel(preview: "Safari", icon: icon, topLevel: titles, path: [titles[0]], items: file))] {
                    let style = state.styles.active
                    let view = ZStack {
                        WallpaperView(style: style, cached: false)
                        AppMenuStripView(model: model, height: 64).frame(width: 760, height: 64)
                    }.injecting(state)
                    if let rep = render(view, size: CGSize(width: 800, height: 110), wait: 0.3) {
                        write(rep, to: options.out.appendingPathComponent("\(name).png"))
                        print("✓ \(name)")
                    }
                }
            }
        }

        // Stretched widgets: lists fill their size, other widgets pick a layout by shape.
        if options.widgetSizes {
            let state = freshState(fromUser: false)
            state.applyStyle(options.styles?.first ?? "work", animated: false)
            let style = state.styles.active
            let now = Date()
            let tasks = (0..<20).map { i in
                GoogleTask(id: "\(i)", title: ["Call the bank", "Book dentist", "Pay rent", "Buy a gift for Dana", "Renew passport",
                                               "Reply to Noa", "Fix the bike", "Plan the weekend"][i % 8] + (i >= 8 ? " \(i / 8 + 1)" : ""),
                           status: "needsAction", due: nil, notes: nil)
            }
            var mail = MailSnapshot.sample(now: now)
            mail.messages += (0..<24).map { i in
                MailMessage(account: "Gmail", received: now.addingTimeInterval(Double(-(i + 3) * 7_200)), messageID: "\(i)",
                            sender: "Sender \(i + 1) <s\(i)@example.com>", subject: "Message number \(i + 1) in the inbox")
            }
            let cases: [(String, WidgetKind, WidgetSize)] = [
                ("Gmail 8×4", .mail, WidgetSize(w: 8, h: 4)), ("Gmail 8×12", .mail, WidgetSize(w: 8, h: 12)),
                ("Gmail 16×8", .mail, WidgetSize(w: 16, h: 8)),
                ("Tasks 8×4", .tasks, WidgetSize(w: 8, h: 4)), ("Tasks 8×12", .tasks, WidgetSize(w: 8, h: 12)),
                ("Tasks 16×8", .tasks, WidgetSize(w: 16, h: 8)),
                ("Clock 12×4", .clock, WidgetSize(w: 12, h: 4)), ("Clock 4×8", .clock, WidgetSize(w: 4, h: 8)),
                ("Clock 8×8", .clock, WidgetSize(w: 8, h: 8)),
            ]
            let metrics = HomeGridMetrics(size: options.sizes[0], style: style)
            var shots: [(String, NSBitmapImageRep)] = []
            for (label, kind, size) in cases {
                let widget = WidgetInstance(kind: kind, col: 0, row: 0, size: size)
                let frame = metrics.frame(widget.rect).size
                let card = StyledWidgetCard(widget: widget, size: frame, style: style) {
                    switch kind {
                    case .mail: AnyView(GmailNative(snapshot: mail, size: size.design, now: now))
                    case .tasks: AnyView(GoogleTasksNative(tasks: tasks, size: size.design))
                    default: AnyView(WidgetContent(widget: widget))
                    }
                }
                .frame(width: frame.width, height: frame.height)
                .padding(20)
                .background(LinearGradient(colors: [.gray.opacity(0.5), .blue.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                .injecting(state)
                if let rep = render(card, size: CGSize(width: frame.width + 40, height: frame.height + 40), wait: 0.5) {
                    shots.append((label, rep))
                }
            }
            if let sheet = contactSheet(shots) {
                write(sheet, to: options.out.appendingPathComponent("widget-sizes.png"))
                print("✓ widget-sizes (\(shots.count) widgets)")
            }
        }

        if let contact = contactSheet(sheet) {
            write(contact, to: options.out.appendingPathComponent("contact-sheet.png"))
        }
        print("→ \(options.out.path)")
        return failures == 0 ? 0 : 1
    }

    // MARK: State

    private static var sandboxCount = 0

    /// Imports `folder` into a sandbox library, then renders the gallery and the
    /// first style on a few of the photos. Returns the number of failures.
    private static func renderPhotos(_ folder: URL, options: Options) -> Int {
        let state = freshState(fromUser: false)
        let library = PhotoLibrary(folder: AppEnvironment.dataDirectory().appendingPathComponent("wallpapers"))
        library.isIndexSource = true
        var result: PhotoLibrary.ImportResult?
        Task { result = await library.importFolder(folder) }
        while result == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let r = result!
        print("✓ imported \(r.added), duplicates \(r.duplicates), failed \(r.failed)")
        for photo in library.photos {
            print("   \(photo.id)  \(photo.pixelWidth)x\(photo.pixelHeight)  \(photo.credit ?? "-")")
        }
        // Analysis review: each photo with its busy cells, subjects, palette and mood.
        let analysisSheet = LazyVGrid(columns: Array(repeating: GridItem(.fixed(420), spacing: 18), count: 4), spacing: 18) {
            ForEach(library.photos) { photo in
                if let analysis = library.analysis(of: photo) {
                    AnalysisTile(photo: photo, analysis: analysis, preview: library.previewURL(of: photo))
                }
            }
        }
        .padding(24)
        .background(Color(white: 0.12))
        .environment(\.colorScheme, .dark)
        let sheetSize = NSHostingView(rootView: analysisSheet).fittingSize
        if let rep = render(analysisSheet, size: sheetSize, wait: 0.5) {
            write(rep, to: options.out.appendingPathComponent("photo-analysis.png"))
            print("✓ photo-analysis")
        }
        for photo in library.photos {
            guard let a = library.analysis(of: photo) else { print("   ⚠️ no analysis: \(photo.id)"); continue }
            print(String(format: "   %@  lum %.2f  quiet %2.0f%%  subjects %d  %@  %@", photo.photographer ?? "-",
                         a.luminance, a.quietShare * 100, a.subjects.count,
                         a.mood.map(\.rawValue).joined(separator: ","), a.palette.joined(separator: " ")))
        }

        // Color engine review: every photo as a full screen, colors taken from the photo.
        if options.colorSheet {
            var shots: [(String, NSBitmapImageRep)] = []
            state.applyStyle(options.styles?.first ?? "minimal", animated: false)
            for photo in library.photos {
                let photoPath = library.url(of: photo).path
                state.styles.update(state.styles.activeID) { $0.customWallpaperPath = photoPath; $0.manualAccent = nil }
                let style = state.styles.active
                // Decode the photo first, as the app has by the time anyone looks.
                let size = options.sizes[0]
                _ = DecodedPhotos.shared.decodeNow(photoPath, maxPixel: Int(max(size.width, size.height) * DecodedPhotos.shared.scale))
                let scene = SnapshotScene(style: style, size: size).injecting(state)
                guard let rep = render(scene, size: size, wait: 0.8) else { continue }
                let d = style.derivedColors
                shots.append(("\(photo.photographer ?? "")  ·  accent \(d?.accent.hex ?? "-")  ·  \(d.map { $0.isLight ? "light" : "dark" } ?? "-")", rep))
                print("   \(photo.photographer ?? "")  accent \(d?.accent.hex ?? "-")  seed \(d?.seed.hex ?? "-")  lum \(String(format: "%.2f", d?.luminance ?? 0)) top \(String(format: "%.2f", d?.topLuminance ?? 0))")
            }
            if let sheet = contactSheet(shots) {
                write(sheet, to: options.out.appendingPathComponent("colors.png"))
                print("✓ colors (\(shots.count) screens)")
            }
        }

        // Layout engine review: each style's widget plan arranged around every photo,
        // the composer's mass (blue) and light (yellow) under it, the chosen shape in the label.
        if options.layoutSheet {
            let size = options.sizes[0]
            for styleID in options.styles ?? ["minimal", "work"] {
                var shots: [(String, NSBitmapImageRep)] = []
                state.applyStyle(styleID, animated: false)
                state.home.updateScreen(size)
                for photo in library.photos {
                    let photoPath = library.url(of: photo).path
                    state.styles.update(styleID) { $0.customWallpaperPath = photoPath }
                    state.home.arrangeStylePlan()
                    let style = state.styles.active
                    _ = DecodedPhotos.shared.decodeNow(photoPath, maxPixel: Int(max(size.width, size.height) * DecodedPhotos.shared.scale))
                    let metrics = HomeGridMetrics(size: size, style: style)
                    let map = state.home.wallpaperMap(for: style)
                    let scene = ZStack(alignment: .topLeading) {
                        SnapshotScene(style: style, size: size)
                        if let map { MassLightOverlay(map: map, metrics: metrics).allowsHitTesting(false) }
                    }.injecting(state)
                    guard let rep = render(scene, size: size, wait: 0.8) else { continue }
                    let widgets = state.home.widgets
                    let onLight = map.map { m in widgets.filter { m.maxLight($0.rect) > Composer.lightLimit } } ?? []
                    let onSubject = map.map { m in widgets.filter { m.touchesSubject($0.rect) } } ?? []
                    let shape: String = {
                        guard let entry = state.home.lastComposition[styleID] else { return "no map" }
                        guard let c = entry else { return "fallback" }
                        return c.shape.rawValue + (c.mirrored ? " (mirrored)" : "")
                    }()
                    let warn = (onLight.isEmpty ? "" : "  ⚠️ light") + (onSubject.isEmpty ? "" : "  ⚠️ subject")
                    shots.append(("\(photo.photographer ?? "")  ·  \(shape)  ·  \(widgets.count) widgets\(warn)", rep))
                    print("   \(styleID)  \(photo.photographer ?? "")  \(shape)  \(widgets.count)\(warn)")
                }
                if let sheet = contactSheet(shots) {
                    write(sheet, to: options.out.appendingPathComponent("layout-\(styleID).png"))
                    print("✓ layout-\(styleID) (\(shots.count) screens)")
                }
            }
        }

        var path: String? = nil
        let gallery = PhotoGallery(selectedPath: Binding(get: { path }, set: { path = $0 }), library: library, columns: 6)
            .padding(24)
            .frame(width: 1400)
            .background(Color(nsColor: .windowBackgroundColor))
        let fitting = NSHostingView(rootView: gallery).fittingSize
        guard let rep = render(gallery, size: fitting, wait: 0.5) else { return 1 }
        write(rep, to: options.out.appendingPathComponent("photo-library.png"))
        print("✓ photo-library")

        let size = options.sizes[0]
        for (n, photo) in library.photos.prefix(3).enumerated() {
            state.applyStyle(options.styles?.first ?? "minimal", animated: false)
            let photoPath = library.url(of: photo).path
            state.styles.update(state.styles.activeID) { $0.customWallpaperPath = photoPath }
            let scene = SnapshotScene(style: state.styles.active, size: size).injecting(state)
            guard let rep = render(scene, size: size, wait: options.wait) else { return 1 }
            write(rep, to: options.out.appendingPathComponent("photo-home-\(n + 1).png"))
            print("✓ photo-home-\(n + 1)  \(photo.credit ?? "")")
        }
        return 0
    }

    /// A new AppState over a private, empty data folder (optionally seeded with the user's files).
    private static func renderReadme(_ state: AppState, size: CGSize, out: URL) {
        state.home.updateScreen(size)
        var ready = false
        Task { await PhotoLibrary.shared.addStarterPhotos(from: URL(fileURLWithPath: "Assets/Wallpapers")); ready = true }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        state.styles.fillPhotos(from: .shared)
        // Widgets that would show this Mac's files, apps or mail stay out.
        let safe: Set<WidgetKind> = [.clock, .weather, .calendar, .nowPlaying, .notes, .todo, .pomodoro, .system]
        let dock = ["Safari", "Mail", "Calendar", "Notes", "Music", "Photos", "Maps"].map { $0 == "Safari" ? "/Applications/Safari.app" : "/System/Applications/\($0).app" }
        for id in ["minimal", "focus", "media", "work"] {
            guard let style = state.styles.style(id), let plan = StylePresets.plan(for: id) else { continue }
            let widgets = state.home.arrangement(of: plan.filter { safe.contains($0.kind) }, for: style)
            let view = DeskPreview(style: style, widgets: widgets, dock: dock, screen: size, width: size.width).injecting(state)
            if let rep = render(view, size: size, wait: 1.5) { write(rep, to: out.appendingPathComponent("readme-\(id).png")); print("✓ readme \(id)") }
        }
    }

    private static func renderSetup(_ state: AppState, size: CGSize, out: URL) {
        state.home.updateScreen(size)
        let model = SetupModel()
        var ready = false
        let began = Date()
        Task {
            // Not run from the app bundle: the starter photos come from the repo.
            await PhotoLibrary.shared.addStarterPhotos(from: URL(fileURLWithPath: "Assets/Wallpapers"))
            state.styles.fillPhotos(from: .shared)
            await model.load(state)
            ready = true
        }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        print(String(format: "  ready in %.1f s, %d photos", Date().timeIntervalSince(began), PhotoLibrary.shared.photos.count))
        for line in model.profile?.lines ?? [] {
            print("  \(line.isOn ? "on " : "off") \(line.interest.rawValue) \(String(format: "%.2f", line.weight))  \(line.apps.joined(separator: ", "))")
        }
        model.suggest(state)
        for step in SetupWizardView.Step.allCases {
            let view = SetupWizardView(model: model, step: step, finish: {}).injecting(state).background(Color(nsColor: .windowBackgroundColor))
            if let rep = render(view, size: SetupWizardView.size, wait: 1.5) {
                write(rep, to: out.appendingPathComponent("setup-\(step.rawValue)-\(step).png"))
                print("✓ setup \(step)")
            }
        }
        for i in 0..<4 {
            if i > 0 { model.another(state) }
            guard let d = model.draft else { continue }
            let view = DeskPreview(style: d.style, widgets: d.widgets, dock: d.recipe.dock, screen: size, width: size.width).injecting(state)
            if let rep = render(view, size: size, wait: 1.5) { write(rep, to: out.appendingPathComponent("setup-desk\(i).png")) }
            if i == 0 {
                // Saving, twice: new styles of their own, everything else untouched.
                let before = state.styles.styles, layouts = before.map { state.home.storedLayout(for: $0.id) }
                let ids = [state.install(d), state.install(state.draft(d.recipe))]
                let kept = Array(state.styles.styles.prefix(before.count)) == before
                    && before.map { state.home.storedLayout(for: $0.id) }.map { $0.map(\.kind) } == layouts.map { $0.map(\.kind) }
                state.applyStyle(ids[0], animated: false)
                // Out to a file and back in, as someone else would get it.
                var back: String?
                Task {
                    if let data = try? state.styleFile(for: ids[0])?.encoded(), let file = try? StyleFile.decode(data) {
                        print("  style file: \(data.count / 1024) KB")
                        back = await state.add(file)
                    } else { back = "" }
                }
                while back == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                let copy = state.styles.style(back ?? ""), original = state.styles.style(ids[0])
                let round = copy?.customWallpaperPath == original?.customWallpaperPath && copy != nil
                    && state.home.layout(for: back ?? "").map(\.rect) == state.home.layout(for: ids[0]).map(\.rect)
                    && state.dock.apps(for: back ?? "") == state.dock.apps(for: ids[0])
                print("\(round ? "✓" : "✗") style file came back as \(copy?.name ?? "nothing") with the same photo, widgets and Dock")
                let same = state.home.widgets.map(\.rect) == d.widgets.map(\.rect) && state.dock.pinned == d.recipe.dock
                print("\(kept && same ? "✓" : "✗") installed \(ids.compactMap { state.styles.style($0)?.name }) others kept: \(kept), as previewed: \(same)")
            }
            print("✓ desk \(i): \(d.widgets.map(\.kind.rawValue).joined(separator: " "))")
        }
    }

    private static func freshState(fromUser: Bool) -> AppState {
        sandboxCount += 1
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanspace-snapshot-\(ProcessInfo.processInfo.processIdentifier)-\(sandboxCount)")
        try? FileManager.default.removeItem(at: dir)
        AppEnvironment.useSandbox(at: dir)
        if fromUser {
            for file in ["home.json", "styles.json", "workspaces.json"] {
                try? FileManager.default.copyItem(at: AppEnvironment.userSupportDirectory.appendingPathComponent(file),
                                                  to: dir.appendingPathComponent(file))
            }
            // The wallpaper library: its lists copied, its pictures linked.
            let from = AppEnvironment.userSupportDirectory.appendingPathComponent("wallpapers"), to = dir.appendingPathComponent("wallpapers")
            try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            for file in ["library.json", "analysis.json"] {
                try? FileManager.default.copyItem(at: from.appendingPathComponent(file), to: to.appendingPathComponent(file))
            }
            for folder in ["photos", "previews"] {
                try? FileManager.default.createSymbolicLink(at: to.appendingPathComponent(folder), withDestinationURL: from.appendingPathComponent(folder))
            }
            // Dock apps per style live in the user's defaults; copy just those keys.
            for key in ["dock.pinnedByStyle", "dock.pinned"] {
                if let value = UserDefaults.standard.object(forKey: key) { AppEnvironment.defaults.set(value, forKey: key) }
            }
        }
        let state = AppState()
        state.systemSideEnabled = false
        state.recents.start()
        state.inbox.start(folders: state.settings.inboxFolders)
        return state
    }

    /// One line per render: grid size and any widget that doesn't fit.
    private static func report(state: AppState, size: CGSize) -> String {
        let metrics = HomeGridMetrics(size: size, style: state.styles.active)
        let bad = state.home.widgets.filter { !HomeGrid.fits($0.rect, columns: metrics.columns, rows: metrics.rows) }
        var line = "grid \(metrics.columns)x\(metrics.rows), \(state.home.widgets.count) widgets"
        if !bad.isEmpty { line += "  ⚠️ outside grid: " + bad.map(\.kind.rawValue).joined(separator: ", ") }
        return line
    }

    // MARK: Rendering

    /// Hosts the view in an offscreen window, lets it settle, and captures it.
    /// A stand-in album cover: a soft two-color gradient.
    static func sampleCover() -> NSImage {
        let img = NSImage(size: NSSize(width: 300, height: 300))
        img.lockFocus()
        NSGradient(colors: [NSColor(red: 0.95, green: 0.45, blue: 0.35, alpha: 1), NSColor(red: 0.45, green: 0.2, blue: 0.65, alpha: 1)])?
            .draw(in: NSRect(x: 0, y: 0, width: 300, height: 300), angle: -45)
        img.unlockFocus()
        return img
    }

    private static func render<V: View>(_ view: V, size: CGSize, wait: TimeInterval) -> NSBitmapImageRep? {
        let rect = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = rect
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Let onAppear, async loads and animations run.
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.close()
        return rep
    }

    private static func write(_ rep: NSBitmapImageRep, to url: URL) {
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// All styles at the first size, side by side in a grid, labelled.
    private static func contactSheet(_ items: [(String, NSBitmapImageRep)]) -> NSBitmapImageRep? {
        guard let first = items.first?.1 else { return nil }
        let thumbW: CGFloat = 720
        let thumbH = thumbW * CGFloat(first.pixelsHigh) / CGFloat(first.pixelsWide)
        let cols = min(3, items.count), rows = Int(ceil(Double(items.count) / Double(cols)))
        let pad: CGFloat = 24, label: CGFloat = 34
        let size = CGSize(width: CGFloat(cols) * (thumbW + pad) + pad,
                          height: CGFloat(rows) * (thumbH + label + pad) + pad)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.1, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .semibold),
                                                    .foregroundColor: NSColor.white]
        for (i, (name, image)) in items.enumerated() {
            let c = i % cols, r = i / cols
            let x = pad + CGFloat(c) * (thumbW + pad)
            let top = size.height - pad - CGFloat(r) * (thumbH + label + pad)
            (name as NSString).draw(at: CGPoint(x: x, y: top - 26), withAttributes: attrs)
            image.draw(in: CGRect(x: x, y: top - label - thumbH, width: thumbW, height: thumbH),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // MARK: Arguments

    private static func parse(_ args: [String]) -> Options? {
        var o = Options()
        var i = 0
        func value() -> String? { i += 1; return i < args.count ? args[i] : nil }
        while i < args.count {
            switch args[i] {
            case "--out": guard let v = value() else { return nil }; o.out = URL(fileURLWithPath: v, isDirectory: true)
            case "--styles": guard let v = value() else { return nil }; o.styles = v.split(separator: ",").map(String.init)
            case "--sizes":
                guard let v = value() else { return nil }
                let sizes = v.split(separator: ",").compactMap { part -> CGSize? in
                    let n = part.split(separator: "x").compactMap { Double($0) }
                    return n.count == 2 ? CGSize(width: n[0], height: n[1]) : nil
                }
                guard !sizes.isEmpty else { return nil }
                o.sizes = sizes
            case "--wait": guard let v = value(), let t = Double(v) else { return nil }; o.wait = t
            case "--from-user": o.fromUser = true
            case "--picker": o.picker = true
            case "--setup": o.setup = true
            case "--readme": o.readme = true
            case "--editing": o.editing = true
            case "--colors": o.colorSheet = true
            case "--layout": o.layoutSheet = true
            case "--widget-sizes": o.widgetSizes = true
            case "--photos": guard let v = value() else { return nil }; o.photos = URL(fileURLWithPath: v, isDirectory: true)
            default: return nil
            }
            i += 1
        }
        return o
    }
}

/// Busy cells tinted red (stronger = busier), subject cells outlined.
private struct BusyOverlay: View {
    let busy: BusyMap
    let metrics: HomeGridMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<(busy.columns * busy.rows), id: \.self) { i in
                let c = busy.cost[i]
                let f = metrics.frame(CellRect(col: i % busy.columns, row: i / busy.columns, w: 1, h: 1))
                if c >= 0.45 {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.red.opacity(c >= BusyMap.subject ? 0.28 : (c - 0.4) * 0.4))
                        .overlay { if c >= BusyMap.subject { RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 2) } }
                        .frame(width: f.width, height: f.height)
                        .offset(x: f.minX, y: f.minY)
                }
            }
        }
    }
}

/// The composer's view of the photo: light cells tinted yellow, mass cells blue,
/// subject cells outlined.
private struct MassLightOverlay: View {
    let map: WallpaperMap
    let metrics: HomeGridMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<(map.columns * map.rows), id: \.self) { i in
                let f = metrics.frame(CellRect(col: i % map.columns, row: i / map.columns, w: 1, h: 1))
                let light = map.light[i], mass = map.mass[i]
                RoundedRectangle(cornerRadius: 6)
                    .fill(light > 0.3 ? Color.yellow.opacity(light * 0.35) : Color.blue.opacity(mass * 0.3))
                    .overlay { if map.subject[i] { RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 2) } }
                    .frame(width: f.width, height: f.height)
                    .offset(x: f.minX, y: f.minY)
            }
        }
    }
}

/// A photo with its analysis drawn on top: busy cells shaded red, quiet ones
/// left clear, Vision's subjects outlined, then palette and mood below.
private struct AnalysisTile: View {
    let photo: LibraryPhoto
    let analysis: PhotoAnalysis
    let preview: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(width: 420, height: 263)
                .overlay {
                    if let image = NSImage(contentsOf: preview) { Image(nsImage: image).resizable() }
                }
                .overlay {
                    GeometryReader { geo in
                        let cw = geo.size.width / CGFloat(PhotoAnalysis.columns)
                        let ch = geo.size.height / CGFloat(PhotoAnalysis.rows)
                        ForEach(0..<(PhotoAnalysis.columns * PhotoAnalysis.rows), id: \.self) { i in
                            let v = analysis.interest[i]
                            Rectangle()
                                .fill(v < 0.35 ? Color.green.opacity(0.18) : Color.red.opacity(0.15 + v * 0.35))
                                .frame(width: cw - 1, height: ch - 1)
                                .offset(x: CGFloat(i % PhotoAnalysis.columns) * cw, y: CGFloat(i / PhotoAnalysis.columns) * ch)
                        }
                        ForEach(Array(analysis.subjects.enumerated()), id: \.offset) { _, r in
                            Rectangle().strokeBorder(.yellow, lineWidth: 2)
                                .frame(width: r.width * geo.size.width, height: r.height * geo.size.height)
                                .offset(x: r.minX * geo.size.width, y: r.minY * geo.size.height)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 4) {
                ForEach(analysis.palette, id: \.self) { hex in
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: hex) ?? .gray).frame(width: 26, height: 16)
                }
                Spacer()
                Text(String(format: "lum %.2f · quiet %.0f%%", analysis.luminance, analysis.quietShare * 100))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                Text(photo.photographer ?? "Photo").font(.caption.weight(.semibold))
                Spacer()
                Text(analysis.mood.map(\.rawValue).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 420)
    }
}

/// What a screen looks like in a style: home, Dock and (when shown) a menu bar stand-in.
private struct SnapshotScene: View {
    let style: Style
    let size: CGSize

    var body: some View {
        ZStack(alignment: .bottom) {
            HomeScreenView(isPrimaryDisplay: true)
            if style.dockShape != .autoHide {
                DockView(onSize: { _ in }).padding(.bottom, style.dockShape.isEdge ? 0 : 4)
            }
        }
        .overlay(alignment: .top) {
            if !style.hideMenuBar {
                Rectangle().fill(.black.opacity(0.18)).frame(height: 24)
                    .overlay(Text("menu bar").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
