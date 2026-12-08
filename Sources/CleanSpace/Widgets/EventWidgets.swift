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

    init(events: [EventRow], now: Date, days count: Int, hidden: Set<String> = [], calendar: Calendar = .current) {
        let shown = events.filter { !hidden.contains($0.calendarID) && $0.end > now }.sorted { $0.start < $1.start }
        let startOfToday = calendar.startOfDay(for: now)
        let limit = calendar.date(byAdding: .day, value: max(1, count), to: startOfToday)!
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

    /// Loads two weeks of events; each widget filters to its own range.
    func refreshEvents() {
        guard hasCalendar else { return }
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 14, to: start)!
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
                .sorted { ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture) }
                .map { ReminderRow(id: $0.calendarItemIdentifier, title: $0.title ?? "",
                                   due: $0.dueDateComponents?.date, color: Color(nsColor: $0.calendar.color)) }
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
                                          days: Int(widget.string("days", "3")) ?? 3, hidden: hidden))
        }
    }

    var body: some View {
        CalendarContent(state: state, size: widget.size, now: now,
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

    private var isSmall: Bool { size.w < 4 }
    private var isLarge: Bool { size.h >= 4 }

    var body: some View {
        Group {
            switch state {
            case .needsAccess:
                VStack(alignment: .leading, spacing: 4) {
                    dateHeader
                    WidgetEmptyState(symbol: "calendar", title: "Show your events here, including Google Calendar.",
                                     actionTitle: "Allow Access…", action: requestAccess)
                }
            case .denied:
                VStack(alignment: .leading, spacing: 4) {
                    dateHeader
                    WidgetEmptyState(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off.",
                                     actionTitle: "Open Settings") { EventService.openPrivacySettings("Privacy_Calendars") }
                }
            case .loading:
                agendaView(CalendarAgenda.sample(now: now)).redacted(reason: .placeholder)
            case .agenda(let agenda):
                agendaView(agenda)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Header: the weekday in red over a big day number, like Apple's widget.
    private var dateHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: -2) {
                Text(now, format: .dateTime.weekday(.wide)).font(.caption.weight(.bold)).foregroundStyle(theme.ink)
                    .textCase(.uppercase)
                Text(now, format: .dateTime.day()).font(theme.hero(isSmall ? 38 : 34, weight: .regular))
                    .neonGlow(.white, radius: 4)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func agendaView(_ agenda: CalendarAgenda) -> some View {
        if isSmall {
            VStack(alignment: .leading, spacing: 6) {
                dateHeader
                if isLarge { list(agenda, limit: 6) } else { upNext(agenda) }
                Spacer(minLength: 0)
            }
        } else if isLarge {
            // A free week gets the month instead of empty space.
            let month = showMonth || agenda.isEmpty
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    dateHeader
                    if month { MonthGrid(now: now).frame(width: 150) }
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
                MonthGrid(now: now).frame(width: 150)
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading) {
                    dateHeader
                    Spacer(minLength: 0)
                    countLine(agenda)
                }
                .frame(width: 84, alignment: .leading)
                list(agenda, limit: 3)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func countLine(_ agenda: CalendarAgenda) -> some View {
        let count = agenda.today.count
        return Text(count == 0 ? "No events" : count == 1 ? "1 event" : "\(count) events")
            .font(.caption).foregroundStyle(.secondary)
    }

    /// Small size: what's on now, else what's next today.
    @ViewBuilder private func upNext(_ agenda: CalendarAgenda) -> some View {
        if let event = agenda.current ?? agenda.today.first(where: { !$0.allDay }) ?? agenda.today.first {
            EventLine(event: event, now: now, compact: true)
            let more = agenda.today.count - 1
            if more > 0 {
                Text("+\(more) more today").font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            freeDay(agenda, compact: true)
        }
    }

    /// As many of the first `limit` events as fit the height: day headers take room
    /// too, so a fixed count can run past the bottom of the widget.
    @ViewBuilder private func list(_ agenda: CalendarAgenda, limit: Int) -> some View {
        if agenda.isEmpty {
            freeDay(agenda, compact: false)
        } else {
            ViewThatFits(in: .vertical) {
                ForEach((1...max(1, limit)).reversed(), id: \.self) { count in
                    rows(agenda, limit: count)
                }
            }
        }
    }

    private func rows(_ agenda: CalendarAgenda, limit: Int) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                if agenda.today.isEmpty {
                    Label("Nothing else today", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(trimmed(agenda, limit: limit), id: \.date) { day in
                    // The header above already says it's today.
                    if !Calendar.current.isDateInToday(day.date) {
                        Text(CalendarAgenda.dayTitle(day.date))
                            .font(.caption2.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                            .padding(.top, 2)
                    }
                    ForEach(day.events) { EventLine(event: $0, now: now, compact: !isLarge) }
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
        VStack(alignment: .leading, spacing: 4) {
            Label(compact ? "Free today" : "No events coming up", systemImage: "sun.max")
                .font(.callout.weight(.medium))
                .symbolRenderingMode(.multicolor)
            if let later = agenda.later ?? agenda.days.first?.events.first {
                Text("Next: \(later.title) · \(CalendarAgenda.dayTitle(later.start))\(later.allDay ? "" : ", " + later.start.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private var googleHint: some View {
        Button { EventService.openInternetAccounts() } label: {
            Label("Add Google Calendar in Internet Accounts", systemImage: "plus.circle")
                .font(.caption)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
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

/// Compact month calendar with today highlighted.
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

        VStack(alignment: .leading, spacing: 4) {
            Text(today.formatted(.dateTime.month(.wide))).font(.caption.weight(.semibold)).foregroundStyle(theme.ink)
                .textCase(.uppercase)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 3) {
                // Header ids are 100+, day ids are the day (or negative for blanks), so the
                // two ForEach never share an id — shared ids made the grid drop the first week.
                ForEach(Array(ordered.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .id(100 + index)
                }
                ForEach(cells, id: \.self) { day in
                    Text(day > 0 ? String(day) : "")
                        .font(.system(size: 10, weight: day == todayNumber ? .bold : .regular))
                        .foregroundStyle(day == todayNumber ? Color.white : Color.primary)
                        .frame(width: 17, height: 15)
                        .background(day == todayNumber ? theme.hue : .clear, in: Circle())
                }
            }
        }
    }
}

/// One event: color bar, title, time (and place), a progress line while it's
/// on, and Join for calls. Click opens it in Calendar.
private struct EventLine: View {
    let event: EventRow
    let now: Date
    var compact = false
    @State private var hovering = false

    private var happening: Bool { event.isHappening(at: now) }
    private var startsSoon: Bool { !event.allDay && event.start > now && event.start.timeIntervalSince(now) < 15 * 60 }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font((compact ? Font.caption : .callout).weight(.semibold)).lineLimit(compact ? 2 : 1)
                HStack(spacing: 4) {
                    if happening {
                        Text("Now").font(.caption2.weight(.bold)).foregroundStyle(event.color)
                    }
                    Text(timeText).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if happening {
                    ProgressView(value: min(1, max(0, now.timeIntervalSince(event.start) / event.end.timeIntervalSince(event.start))))
                        .progressViewStyle(.linear).tint(event.color).controlSize(.mini)
                }
            }
            Spacer(minLength: 0)
            if let url = event.meetingURL, happening || startsSoon {
                Button("Join") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderedProminent).controlSize(.mini).tint(event.color)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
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

// MARK: - Reminders

struct RemindersWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var service = EventService.shared
    @State private var newTitle = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: "Reminders", systemImage: "checklist") {
                if service.hasReminders { Text("\(service.reminders.count)").font(.headline) }
            }
            if !service.hasReminders {
                AccessPrompt(text: "See and complete your reminders.",
                             denied: EventAccess(service.reminderAccess) == .denied) { Task { await service.requestReminders() } }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(service.reminders) { reminder in
                            HStack(alignment: .top, spacing: 8) {
                                Button { service.complete(reminder.id) } label: {
                                    Image(systemName: "circle").foregroundStyle(reminder.color)
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(reminder.title).font(.callout)
                                    if let due = reminder.due {
                                        Text(due, format: .relative(presentation: .named))
                                            .font(.caption)
                                            .foregroundStyle(due < .now ? .red : .secondary)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                if widget.bool("add", true) {
                    TextField("New reminder", text: $newTitle)
                        .textFieldStyle(.plain)
                        .onSubmit { service.addReminder(newTitle); newTitle = "" }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            service.refreshStatus()
            service.refreshReminders()
        }
    }
}

struct AccessPrompt: View {
    let text: String
    var denied = false
    var settingsPane = "Privacy_Reminders"
    let request: () -> Void
    var body: some View {
        if denied {
            WidgetEmptyState(symbol: "lock", title: "Access is off in System Settings.",
                             actionTitle: "Open Settings") { EventService.openPrivacySettings(settingsPane) }
        } else {
            WidgetEmptyState(symbol: "lock", title: text, actionTitle: "Allow Access…", action: request)
        }
    }
}
