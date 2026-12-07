import SwiftUI
import EventKit

struct EventRow: Identifiable, Hashable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
}

struct ReminderRow: Identifiable, Hashable {
    let id: String
    let title: String
    let due: Date?
    let color: Color
}

/// Shared EventKit access for the Calendar and Reminders widgets.
@MainActor
final class EventService: ObservableObject {
    static let shared = EventService()

    @Published private(set) var calendarAccess = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var reminderAccess = EKEventStore.authorizationStatus(for: .reminder)
    @Published private(set) var events: [EventRow] = []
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
            .map { EventRow(id: $0.calendarItemIdentifier + "\($0.startDate.timeIntervalSince1970)",
                            title: $0.title ?? "", start: $0.startDate, end: $0.endDate,
                            allDay: $0.isAllDay, color: Color(nsColor: $0.calendar.color)) }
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
}

// MARK: - Calendar

struct CalendarWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var service = EventService.shared

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            events
            if widget.bool("month", false) && widget.size.w >= 4 {
                MonthGrid().frame(width: 150)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            service.refreshStatus()
            while !Task.isCancelled {
                service.refreshEvents()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Date.now, format: .dateTime.weekday(.wide)).font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                Spacer()
                Text(Date.now, format: .dateTime.day()).font(.title.weight(.semibold))
            }
            if !service.hasCalendar {
                AccessPrompt(text: "Show your upcoming events.") { Task { await service.requestCalendar() } }
            } else if visible.isEmpty {
                Text("No upcoming events").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(groups, id: \.0) { day, rows in
                    Text(dayTitle(day)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(rows) { EventLine(event: $0) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var visible: [EventRow] {
        let days = Int(widget.string("days", "3")) ?? 3
        let limit = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: .now))!
        return service.events.filter { $0.start < limit }
    }

    private var groups: [(Date, [EventRow])] {
        let grouped = Dictionary(grouping: visible) { Calendar.current.startOfDay(for: max($0.start, .now)) }
        return grouped.keys.sorted().map { ($0, grouped[$0]!) }
    }

    private func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "TODAY" }
        if Calendar.current.isDateInTomorrow(day) { return "TOMORROW" }
        return day.formatted(.dateTime.weekday(.wide).day().month()).uppercased()
    }
}

/// Compact month calendar with today highlighted.
struct MonthGrid: View {
    var body: some View {
        let cal = Calendar.current
        let today = Date.now
        let month = cal.dateInterval(of: .month, for: today)!
        let firstWeekday = cal.component(.weekday, from: month.start)
        let lead = (firstWeekday - cal.firstWeekday + 7) % 7
        let days = cal.range(of: .day, in: .month, for: today)!.count
        let todayNumber = cal.component(.day, from: today)
        let symbols = cal.veryShortWeekdaySymbols
        let ordered = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
        let cells: [Int?] = Array(repeating: nil, count: lead) + (1...days).map { $0 }

        VStack(alignment: .leading, spacing: 4) {
            Text(today.formatted(.dateTime.month(.wide))).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 3) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    Text(day.map(String.init) ?? "")
                        .font(.system(size: 10, weight: day == todayNumber ? .bold : .regular))
                        .frame(width: 17, height: 15)
                        .background(day == todayNumber ? Color.accentColor.opacity(0.85) : .clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
    }
}

private struct EventLine: View {
    let event: EventRow
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(event.allDay ? "All day" : "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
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
                AccessPrompt(text: "See and complete your reminders.") { Task { await service.requestReminders() } }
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
    let request: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.callout).foregroundStyle(.secondary)
            Button("Allow Access…", action: request).controlSize(.small)
        }
    }
}
