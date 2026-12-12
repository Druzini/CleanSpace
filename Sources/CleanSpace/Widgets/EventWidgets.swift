import SwiftUI
import EventKit

struct EventRow: Identifiable, Hashable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
    var calendarID = ""
    var location: String? = nil
    /// Zoom / Meet / Teams link found in the event, for a Join button.
    var meetingURL: URL? = nil
    /// EventKit's identifier, to open the event in Calendar.
    var eventID: String? = nil

    func isHappening(at now: Date) -> Bool { !allDay && start <= now && end > now }
}

struct ReminderRow: Identifiable, Hashable {
    let id: String
    let title: String
    let due: Date?
    var hasTime = true
    let color: Color
}

/// One calendar the user can show or hide in the widget.
struct CalendarChoice: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
    let color: Color
}

/// Finds a video-call link in an event's URL, location or notes.
enum MeetingLink {
    private static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com"]

    static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
            for match in matches {
                guard let url = match.url, let host = url.host?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}

/// The widget's view of the calendar: what's on now, what's next, and the
/// coming days grouped. Pure, so it's tested without EventKit.
struct CalendarAgenda {
    struct Day: Hashable { let date: Date; let events: [EventRow] }

    let days: [Day]
    let current: EventRow?
    let next: EventRow?
    /// The first event after the shown range, for "nothing today" days.
    let later: EventRow?

    /// How many events fill a calendar widget of this size (grid cells), the last one partly
    /// showing so it's clear the list scrolls.
    static func capacity(_ size: WidgetSize) -> Int {
        let list = Double(size.h) * 46 - 16 - 68      // minus the gap, the header and the padding
        return max(1, Int((list / 44).rounded(.up)))
    }

    /// `count` days from today. When those hold fewer than `atLeast` events the agenda goes on,
    /// whole days at a time, so a bigger widget shows more instead of empty space.
    init(events: [EventRow], now: Date, days count: Int, atLeast: Int = 0, hidden: Set<String> = [], calendar: Calendar = .current) {
        let shown = events.filter { !hidden.contains($0.calendarID) && $0.end > now }.sorted { $0.start < $1.start }
        let startOfToday = calendar.startOfDay(for: now)
        var limit = calendar.date(byAdding: .day, value: max(1, count), to: startOfToday)!
        while shown.count(where: { $0.start < limit }) < atLeast, let following = shown.first(where: { $0.start >= limit }) {
            limit = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: following.start))!
        }
        let inRange = shown.filter { $0.start < limit }
        let grouped = Dictionary(grouping: inRange) { calendar.startOfDay(for: max($0.start, now)) }
        days = grouped.keys.sorted().map { Day(date: $0, events: grouped[$0]!.sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }) }
        current = inRange.first { $0.isHappening(at: now) }
        next = inRange.first { !$0.allDay && $0.start > now }
        later = shown.first { $0.start >= limit }
    }

    var isEmpty: Bool { days.isEmpty }
    var today: [EventRow] { days.first.map { Calendar.current.isDateInToday($0.date) ? $0.events : [] } ?? [] }

    static func dayTitle(_ day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).day().month())
    }
}

enum EventAccess: Equatable {
    case notAsked, granted, denied
    init(_ status: EKAuthorizationStatus) {
        switch status {
        case .fullAccess: self = .granted
        case .notDetermined: self = .notAsked
        default: self = .denied     // denied, restricted, or write-only
        }
    }
}

/// Shared EventKit access for the Calendar and Reminders widgets.
@MainActor
final class EventService: ObservableObject {
    static let shared = EventService()

    @Published private(set) var calendarAccess = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var reminderAccess = EKEventStore.authorizationStatus(for: .reminder)
    @Published private(set) var events: [EventRow] = []
    /// False until events were read once (the loading state).
    @Published private(set) var eventsLoaded = false
    @Published private(set) var calendars: [CalendarChoice] = []
    @Published private(set) var reminders: [ReminderRow] = []

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAll() }
        }
    }

    var hasCalendar: Bool { calendarAccess == .fullAccess }
    var hasReminders: Bool { reminderAccess == .fullAccess }

    /// A Google account is set up in Internet Accounts (its calendars sync through macOS).
    var hasGoogleCalendar: Bool {
        calendars.contains { $0.account.lowercased().contains("google") || $0.account.lowercased().contains("gmail") }
    }

    func refreshStatus() {
        calendarAccess = EKEventStore.authorizationStatus(for: .event)
        reminderAccess = EKEventStore.authorizationStatus(for: .reminder)
    }

    func requestCalendar() async {
        _ = try? await store.requestFullAccessToEvents()
        refreshStatus()
        refreshEvents()
    }

    func requestReminders() async {
        _ = try? await store.requestFullAccessToReminders()
        refreshStatus()
        refreshReminders()
    }

    func refreshAll() {
        refreshEvents()
        refreshReminders()
    }

    /// Loads two months of events; each widget filters to its own range.
    func refreshEvents() {
        guard hasCalendar else { return }
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 60, to: start)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { $0.endDate > .now }
            .sorted { $0.startDate < $1.startDate }
            .map { e in
                EventRow(id: e.calendarItemIdentifier + "\(e.startDate.timeIntervalSince1970)",
                         title: e.title ?? "", start: e.startDate, end: e.endDate,
                         allDay: e.isAllDay, color: Color(nsColor: e.calendar.color),
                         calendarID: e.calendar.calendarIdentifier,
                         location: e.location.flatMap { $0.isEmpty ? nil : $0 },
                         meetingURL: MeetingLink.find(in: [e.url?.absoluteString, e.location, e.notes]),
                         eventID: e.eventIdentifier)
            }
        calendars = store.calendars(for: .event)
            .map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, account: $0.source.title, color: Color(nsColor: $0.color)) }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        eventsLoaded = true
    }

    func refreshReminders() {
        guard hasReminders else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] items in
            let rows = (items ?? [])
                .sorted { a, b in
                    func due(_ r: EKReminder) -> Date { r.dueDateComponents.flatMap { $0.date ?? Calendar.current.date(from: $0) } ?? .distantFuture }
                    return due(a) < due(b)
                }
                .map { item -> ReminderRow in
                    // Components often come without a calendar, so `.date` alone can be nil.
                    let parts = item.dueDateComponents
                    let due = parts.flatMap { $0.date ?? Calendar.current.date(from: $0) }
                    return ReminderRow(id: item.calendarItemIdentifier, title: item.title ?? "", due: due,
                                       hasTime: parts?.hour != nil, color: Color(nsColor: item.calendar.color))
                }
            Task { @MainActor in self?.reminders = rows }
        }
    }

    func complete(_ id: String) {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = true
        try? store.save(reminder, commit: true)
        reminders.removeAll { $0.id == id }
    }

    func addReminder(_ title: String) {
        guard hasReminders, !title.isEmpty, let list = store.defaultCalendarForNewReminders() else { return }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        try? store.save(reminder, commit: true)
        refreshReminders()
    }

    // Opening things

    /// Shows the event in Calendar (falls back to the day).
    static func open(_ event: EventRow) {
        if let id = event.eventID?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"), NSWorkspace.shared.open(url) {
            return
        }
        openCalendar()
    }

    static func openCalendar() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    static func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    static func openInternetAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Calendar

struct CalendarWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var service = EventService.shared
    @State private var now = Date()

    private var hidden: Set<String> {
        Set(widget.string("hidden").split(separator: ",").map(String.init))
    }

    private var state: CalendarContent.State {
        switch EventAccess(service.calendarAccess) {
        case .notAsked: return .needsAccess
        case .denied: return .denied
        case .granted:
            guard service.eventsLoaded else { return .loading }
            return .agenda(CalendarAgenda(events: service.events, now: now,
                                          days: Int(widget.string("days", "3")) ?? 3,
                                          atLeast: CalendarAgenda.capacity(widget.size), hidden: hidden))
        }
    }

    var body: some View {
        CalendarContent(state: state, size: widget.size.design, now: now,
                        showMonth: widget.bool("month", false), showGoogleHint: !service.hasGoogleCalendar,
                        requestAccess: { Task { await service.requestCalendar() } })
            .task {
                service.refreshStatus()
                while !Task.isCancelled {
                    now = Date()
                    service.refreshEvents()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

/// The Calendar widget's look for every size and state. Also used for snapshots.
struct CalendarContent: View {
    enum State {
        case needsAccess, denied, loading
        case agenda(CalendarAgenda)
    }

    let state: State
    let size: WidgetSize
    var now = Date()
    var showMonth = false
    var showGoogleHint = false
    var requestAccess: () -> Void = {}
    @Environment(\.widgetTheme) private var theme
    @Environment(\.cardHasBand) private var hasBand
    @Environment(\.nativeLook) private var native

    private var isSmall: Bool { size.w < 4 }
    private var isLarge: Bool { size.h >= 4 }

    var body: some View {
        Group {
            switch state {
            case .needsAccess:
                M3EmptyState(symbol: "calendar", title: "Show your events here, including Google Calendar.",
                             actionTitle: "Allow Access…", action: requestAccess, compact: isSmall && !isLarge)
            case .denied:
                M3EmptyState(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off.",
                             actionTitle: "Open Settings", action: { EventService.openPrivacySettings("Privacy_Calendars") },
                             compact: isSmall && !isLarge)
            case .loading:
                agendaView(CalendarAgenda.sample(now: now)).redacted(reason: .placeholder)
            case .agenda(let agenda):
                if native && !showMonth {
                    CalendarNative(agenda: agenda, size: size, now: now)
                } else {
                    agendaView(agenda)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Header: today's number in a scalloped cookie, the weekday and month beside it.
    @ViewBuilder private func dateHeader(stacked: Bool = false) -> some View {
        if hasBand {
            // The date rides on the card's band, so the body is all events.
            M3Header(title: isSmall ? now.formatted(.dateTime.weekday(.abbreviated).day()) : now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)), symbol: "calendar")
        } else {
            cookieDate(stacked: stacked)
        }
    }

    private func cookieDate(stacked: Bool) -> some View {
        let number = Text(now, format: .dateTime.day())
            .font(theme.type.display(26, .bold))
            .foregroundStyle(theme.m3.onPrimary)
            .frame(width: 52, height: 52)
            .background(ExpressiveShape(kind: .cookie9).fill(theme.m3.primary))
            .neonGlow(theme.m3.primary, radius: 6)
        let words = VStack(alignment: .leading, spacing: 0) {
            Text(now, format: .dateTime.weekday(.wide)).font(theme.type.title(15)).foregroundStyle(theme.m3.onSurface)
            Text(now, format: .dateTime.month(.wide)).font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: 6) { number; words }
            } else {
                HStack(spacing: 10) { number; words; Spacer(minLength: 0) }
            }
        }
    }

    @ViewBuilder private func agendaView(_ agenda: CalendarAgenda) -> some View {
        if isSmall {
            VStack(alignment: .leading, spacing: 10) {
                dateHeader()
                if isLarge { list(agenda, limit: 6) } else { upNext(agenda) }
                Spacer(minLength: 0)
            }
        } else if isLarge {
            // A free week gets the month instead of empty space.
            let month = showMonth || agenda.isEmpty
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    dateHeader()
                    if month { MonthGrid(now: now).frame(width: 168) }
                }
                list(agenda, limit: month ? 3 : 6)
                Spacer(minLength: 0)
                // Only where it fits: under a short list, never pushing events out.
                if showGoogleHint && (!showMonth || agenda.isEmpty) { googleHint }
            }
        } else if showMonth {
            // Medium with the month: the month already shows today, so the events get the rest.
            HStack(alignment: .top, spacing: 14) {
                list(agenda, limit: 3)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                MonthGrid(now: now).frame(width: 158)
            }
        } else if hasBand {
            VStack(alignment: .leading, spacing: 0) {
                dateHeader()
                list(agenda, limit: 3)
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading) {
                    dateHeader(stacked: true)
                    Spacer(minLength: 0)
                    countLine(agenda)
                }
                .frame(width: 92, alignment: .leading)
                list(agenda, limit: 3)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func countLine(_ agenda: CalendarAgenda) -> some View {
        let count = agenda.today.count
        return M3Chip(text: count == 0 ? "Free" : count == 1 ? "1 event" : "\(count) events", tonal: true)
    }

    /// Small size: what's on now, else what's next today.
    @ViewBuilder private func upNext(_ agenda: CalendarAgenda) -> some View {
        if let event = agenda.current ?? agenda.today.first(where: { !$0.allDay }) ?? agenda.today.first {
            EventLine(event: event, now: now, compact: true, first: true, last: true)
            let more = agenda.today.count - 1
            if more > 0 { M3Chip(text: "+\(more) today", tonal: true) }
        } else {
            freeDay(agenda, compact: true)
        }
    }

    /// Every event in the agenda's days, filling the widget and scrolling past it.
    /// (`limit` was the old fixed count; the list now grows with the widget.)
    @ViewBuilder private func list(_ agenda: CalendarAgenda, limit: Int) -> some View {
        if agenda.isEmpty {
            freeDay(agenda, compact: false)
        } else {
            GoogleScroll { rows(agenda, limit: Int.max) }
        }
    }

    private func rows(_ agenda: CalendarAgenda, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if agenda.today.isEmpty {
                Label("Nothing else today", systemImage: "checkmark.circle.fill")
                    .font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
            ForEach(trimmed(agenda, limit: limit), id: \.date) { day in
                VStack(alignment: .leading, spacing: 2) {
                    // The header above already says it's today.
                    if !Calendar.current.isDateInToday(day.date) {
                        Text(CalendarAgenda.dayTitle(day.date))
                            .font(theme.type.label(11, .bold)).foregroundStyle(theme.m3.primary)
                            .padding(.leading, 4).padding(.bottom, 2)
                    }
                    ForEach(Array(day.events.enumerated()), id: \.element.id) { i, event in
                        EventLine(event: event, now: now, compact: !isLarge,
                                  first: i == 0, last: i == day.events.count - 1)
                    }
                }
            }
        }
    }

    /// The first `limit` events, keeping their day groups.
    private func trimmed(_ agenda: CalendarAgenda, limit: Int) -> [CalendarAgenda.Day] {
        var left = limit
        var result: [CalendarAgenda.Day] = []
        for day in agenda.days where left > 0 {
            let events = Array(day.events.prefix(left))
            left -= events.count
            result.append(.init(date: day.date, events: events))
        }
        return result
    }

    /// An empty day, said nicely, with a peek at what's coming.
    private func freeDay(_ agenda: CalendarAgenda, compact: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.m3.onTertiaryContainer)
                .frame(width: 38, height: 38)
                .background(ExpressiveShape(kind: .sunny).fill(theme.m3.tertiaryContainer))
            VStack(alignment: .leading, spacing: 2) {
                Text(compact ? "Free today" : "No events coming up")
                    .font(theme.type.title(14)).foregroundStyle(theme.m3.onSurface)
                if let later = agenda.days.first?.events.first ?? agenda.later {
                    Text("Next: \(later.title) · \(CalendarAgenda.dayTitle(later.start))\(later.allDay ? "" : ", " + later.start.formatted(date: .omitted, time: .shortened))")
                        .font(theme.type.body(11)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(2)
                }
            }
        }
        .m3Row(first: true, last: true)
    }

    private var googleHint: some View {
        M3Button(title: "Add Google Calendar", symbol: "plus") { EventService.openInternetAccounts() }
    }
}

extension CalendarAgenda {
    /// Stand-in events for the loading skeleton and snapshots.
    static func sample(now: Date = Date()) -> CalendarAgenda {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        func at(_ day: Int, _ hour: Double) -> Date { today.addingTimeInterval(Double(day) * 86_400 + hour * 3600) }
        let hour = Double(cal.component(.hour, from: now)) + Double(cal.component(.minute, from: now)) / 60
        let events = [
            EventRow(id: "1", title: "Design review", start: at(0, hour - 0.25), end: at(0, hour + 0.5), allDay: false, color: .blue,
                     meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")),
            EventRow(id: "2", title: "Lunch with Noa", start: at(0, hour + 1.5), end: at(0, hour + 2.5), allDay: false, color: .green,
                     location: "Café Xoho"),
            EventRow(id: "3", title: "Ship Phase 3", start: at(0, hour + 4), end: at(0, hour + 5), allDay: false, color: .orange),
            EventRow(id: "4", title: "Gym", start: at(1, 8), end: at(1, 9), allDay: false, color: .pink),
            EventRow(id: "5", title: "Mom's birthday", start: at(1, 0), end: at(2, 0), allDay: true, color: .purple),
            EventRow(id: "6", title: "Sprint planning", start: at(1, 10), end: at(1, 11), allDay: false, color: .blue,
                     meetingURL: URL(string: "https://zoom.us/j/123")),
            EventRow(id: "7", title: "Dentist", start: at(2, 15), end: at(2, 16), allDay: false, color: .green),
        ]
        return CalendarAgenda(events: events, now: now, days: 3)
    }
}

/// Edit Widget: which calendars to show, and where Google Calendar comes from.
struct CalendarChoices: View {
    let widgetID: UUID
    @EnvironmentObject private var home: HomeStore
    @ObservedObject private var service = EventService.shared

    var body: some View {
        let hidden = home.binding(widgetID, "hidden")
        let set = Set(hidden.wrappedValue.split(separator: ",").map(String.init))
        Group {
            ForEach(Dictionary(grouping: service.calendars, by: \.account).sorted { $0.key < $1.key }, id: \.key) { account, calendars in
                Text(account).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(calendars) { calendar in
                    Toggle(isOn: Binding(get: { !set.contains(calendar.id) }, set: { show in
                        var next = set
                        if show { next.remove(calendar.id) } else { next.insert(calendar.id) }
                        hidden.wrappedValue = next.sorted().joined(separator: ",")
                    })) {
                        Label { Text(calendar.title) } icon: { Circle().fill(calendar.color).frame(width: 8, height: 8) }
                    }
                }
            }
            if !service.hasGoogleCalendar {
                Button("Add Google Calendar…") { EventService.openInternetAccounts() }
                Text("Add your Google account in System Settings ▸ Internet Accounts with Calendars on. Its calendars then show up here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Compact month calendar: today in a filled cookie, weekends softer.
struct MonthGrid: View {
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let cal = Calendar.current
        let today = now
        let month = cal.dateInterval(of: .month, for: today)!
        let firstWeekday = cal.component(.weekday, from: month.start)
        let lead = (firstWeekday - cal.firstWeekday + 7) % 7
        let days = cal.range(of: .day, in: .month, for: today)!.count
        let todayNumber = cal.component(.day, from: today)
        let symbols = cal.veryShortWeekdaySymbols
        let ordered = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
        let blanks = (0..<lead).map { -$0 - 1 }  // negative ids: empty leading cells
        let cells = blanks + Array(1...days)

        VStack(alignment: .leading, spacing: 6) {
            Text(today.formatted(.dateTime.month(.wide))).font(theme.type.label(12, .bold)).foregroundStyle(theme.m3.primary)
                .padding(.leading, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 2) {
                // Header ids are 100+, day ids are the day (or negative for blanks), so the
                // two ForEach never share an id — shared ids made the grid drop the first week.
                ForEach(Array(ordered.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol).font(.system(size: 9, weight: .bold, design: theme.type.design))
                        .foregroundStyle(theme.m3.onSurfaceVariant)
                        .id(100 + index)
                }
                ForEach(cells, id: \.self) { day in
                    let isToday = day == todayNumber
                    Text(day > 0 ? String(day) : "")
                        .font(.system(size: 10, weight: isToday ? .heavy : .medium, design: theme.type.design))
                        .foregroundStyle(isToday ? theme.m3.onPrimary : day < todayNumber ? theme.m3.onSurfaceVariant.opacity(0.6) : theme.m3.onSurface)
                        .frame(width: 19, height: 17)
                        .background(isToday ? ExpressiveShape(kind: .cookie6).fill(theme.m3.primary).frame(width: 22, height: 22) : nil)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.m3.surfaceContainerHighest))
        }
    }
}

/// One event in a connected list: color pill, title, time (and place), a wavy
/// progress line while it's on, and Join for calls. Click opens it in Calendar.
private struct EventLine: View {
    let event: EventRow
    let now: Date
    var compact = false
    var first = true
    var last = true
    @State private var hovering = false
    @Environment(\.widgetTheme) private var theme

    private var happening: Bool { event.isHappening(at: now) }
    private var startsSoon: Bool { !event.allDay && event.start > now && event.start.timeIntervalSince(now) < 15 * 60 }
    private var joinURL: URL? { happening || startsSoon ? event.meetingURL : nil }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Capsule().fill(event.color).frame(width: 5).frame(maxHeight: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(theme.type.label(compact ? 12 : 13, .semibold))
                    .foregroundStyle(happening ? theme.m3.onPrimaryContainer : theme.m3.onSurface)
                    .lineLimit(compact ? 2 : 1)
                HStack(spacing: 4) {
                    if happening {
                        Text("Now").font(theme.type.label(10, .heavy)).foregroundStyle(theme.m3.onPrimary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(theme.m3.primary))
                    }
                    Text(timeText).font(theme.type.body(11)).foregroundStyle(happening ? theme.m3.onPrimaryContainer.opacity(0.8) : theme.m3.onSurfaceVariant)
                        .lineLimit(1)
                }
                if happening || (compact && joinURL != nil) {
                    HStack(spacing: 8) {
                        if happening {
                            M3WavyBar(progress: min(1, max(0, now.timeIntervalSince(event.start) / event.end.timeIntervalSince(event.start))), height: 6)
                                .frame(height: 6)
                        } else {
                            Spacer(minLength: 0)
                        }
                        // Narrow rows: Join is a round button under the text, so the title keeps its width.
                        if compact, let url = joinURL {
                            M3IconButton(symbol: "video.fill", size: 30, prominent: true) { NSWorkspace.shared.open(url) }
                                .help("Join")
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if !compact, let url = joinURL {
                M3Button(title: "Join", symbol: "video.fill", filled: true) { NSWorkspace.shared.open(url) }
                    .fixedSize()
            }
        }
        .m3Row(first: first, last: last,
               fill: happening ? theme.m3.primaryContainer : hovering ? theme.m3.surfaceContainerHigh : nil)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { EventService.open(event) }
        .help(event.location.map { "\(event.title) · \($0)" } ?? event.title)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var timeText: String {
        if event.allDay { return "All day" }
        let time = "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
        if !compact, let place = event.location { return "\(time) · \(place)" }
        return time
    }
}
