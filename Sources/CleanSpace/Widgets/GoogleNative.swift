import SwiftUI
import AppKit

// The look of Google's own home-screen widgets (Material 3 Expressive, 2025–26):
// one dynamic-color surface with large corners, a quiet title at the top left,
// a pill action at the top right, and content laid straight on the surface.

extension WidgetKind {
    /// Widgets drawn like their app's official widget, with no shared card chrome.
    var nativeLook: Bool {
        switch self {
        case .mail, .tasks, .calendar: true
        default: false
        }
    }
}

private struct NativeLookKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var nativeLook: Bool {
        get { self[NativeLookKey.self] }
        set { self[NativeLookKey.self] = newValue }
    }
}

enum GoogleSurface {
    /// Google's dynamic color: every role is a tone of the wallpaper's hue.
    /// `surfaceContainer` is the widget, `surfaceContainerHigh` the cards on it,
    /// `primary`/`onPrimary` the pill button.
    static func scheme(seed: Color, dark: Bool) -> MaterialScheme {
        let h = MaterialScheme.hue(of: seed)
        let t = MaterialScheme.tone
        var m = MaterialScheme(seed: seed, dark: dark)
        if dark {
            m.surfaceContainer = t(h, 0.62, 20)
            m.surfaceContainerHigh = t(h, 0.52, 30)
            m.surfaceContainerHighest = t(h, 0.5, 36)
            m.primary = t(h, 0.8, 82)
            m.onPrimary = t(h, 0.7, 16)
            m.onSurface = t(h, 0.2, 95)
            m.onSurfaceVariant = t(h, 0.25, 82)
            m.outlineVariant = t(h, 0.3, 70)
        } else {
            m.surfaceContainer = t(h, 1.0, 94.5)
            m.surfaceContainerHigh = t(h, 0.8, 99)
            m.surfaceContainerHighest = t(h, 0.5, 90)
            m.primary = t(h, 0.62, 40)
            m.onPrimary = .white
            m.onSurface = t(h, 0.25, 12)
            m.onSurfaceVariant = t(h, 0.15, 34)
            m.outlineVariant = t(h, 0.2, 30)
        }
        return m
    }
}

/// The pill at the top right of Google's widgets (compose, add).
struct GooglePill: View {
    let symbol: String
    var help: String = ""
    var compact = false
    let action: () -> Void
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.m3.onPrimary)
                .frame(width: compact ? 40 : 52, height: 32)
                .background(Capsule().fill(theme.m3.primary))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Title row: optional leading glyph, the title, the pill.
struct GoogleHeader<Leading: View>: View {
    let title: String
    var caret = false
    var pill: (symbol: String, help: String, action: () -> Void)?
    var onTitle: (() -> Void)?
    var compact = false
    @ViewBuilder var leading: Leading
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                leading
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                    .layoutPriority(1)
                if caret {
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7))
                }
            }
            .foregroundStyle(theme.m3.onSurface)
            .contentShape(Rectangle())
            .onTapGesture { onTitle?() }
            Spacer(minLength: 4)
            if let pill { GooglePill(symbol: pill.symbol, help: pill.help, compact: compact, action: pill.action) }
        }
        .frame(height: 34)
    }
}

extension GoogleHeader where Leading == EmptyView {
    init(title: String, caret: Bool = false, pill: (symbol: String, help: String, action: () -> Void)? = nil,
         onTitle: (() -> Void)? = nil, compact: Bool = false) {
        self.init(title: title, caret: caret, pill: pill, onTitle: onTitle, compact: compact) { EmptyView() }
    }
}

/// A list that fades at the bottom edge instead of being cut.
struct GoogleScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) { content }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - Gmail

/// Gmail's widget: "Inbox (n)", a compose pill, and a card per unread message
/// (sender and date, subject, preview).
struct GmailNative: View {
    let snapshot: MailSnapshot
    let size: WidgetSize
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    private var countText: String { snapshot.unread > 99 ? "99+" : "\(snapshot.unread)" }
    private var tiny: Bool { size.w <= 2 && size.h <= 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GoogleHeader(title: tiny ? countText : (snapshot.unread > 0 ? "Inbox (\(countText))" : "Inbox"),
                         pill: tiny ? nil : ("pencil", "Compose", Self.compose),
                         onTitle: MailMonitor.openGmail) {
                Image(systemName: "envelope").font(.system(size: 17, weight: .regular))
            }
            if snapshot.messages.isEmpty {
                Spacer(minLength: 0)
                Text("No new mail in Primary")
                    .font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                GoogleScroll {
                    VStack(spacing: 6) {
                        ForEach(snapshot.messages) { m in card(m) }
                    }
                }
            }
        }
    }

    private func card(_ m: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(m.senderName).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.dateText(m.received, now: now)).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(theme.m3.onSurface)
            if !tiny {
                Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                if !m.preview.isEmpty && size.w >= 4 {
                    Text(m.preview).font(.system(size: 12)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                }
            } else {
                Text(m.subject).font(.system(size: 12)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.m3.surfaceContainerHigh))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { MailMonitor.open(m) }
    }

    /// Gmail's list dates: a time today, "Jan 13" this year, "12/30/2025" before.
    static func dateText(_ d: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return d.formatted(date: .omitted, time: .shortened) }
        if cal.isDate(d, equalTo: now, toGranularity: .year) { return d.formatted(.dateTime.month(.abbreviated).day()) }
        return d.formatted(date: .numeric, time: .omitted)
    }

    static func compose() {
        NSWorkspace.shared.open(URL(string: "https://mail.google.com/mail/u/0/?view=cm&fs=1")!)
    }
}

// MARK: - Google Tasks

/// Google Tasks' widget: the list name with a caret, a "+" pill, and plain rows
/// with an outlined circle.
struct GoogleTasksNative: View {
    let tasks: [GoogleTask]
    let size: WidgetSize
    var toggle: (GoogleTask) -> Void = { _ in }
    var add: (String) -> Void = { _ in }
    @Environment(\.widgetTheme) private var theme
    @State private var adding = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let open = tasks.filter { !$0.done }
        VStack(alignment: .leading, spacing: 4) {
            GoogleHeader(title: size.w < 4 ? "Tasks" : "My Tasks", caret: true,
                         pill: ("plus", "Add a task", { adding.toggle(); focused = adding }),
                         onTitle: { NSWorkspace.shared.open(URL(string: "https://tasks.google.com/")!) },
                         compact: size.w < 4)
            if adding {
                HStack(spacing: 14) {
                    Circle().strokeBorder(theme.m3.onSurfaceVariant, lineWidth: 1.6).frame(width: 20, height: 20)
                    TextField("New task", text: $draft)
                        .textFieldStyle(.plain).font(.system(size: 14)).focused($focused)
                        .onSubmit {
                            let t = draft.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { add(t) }
                            draft = ""; adding = false
                        }
                        .onExitCommand { draft = ""; adding = false }
                }
                .padding(.horizontal, 4).frame(height: 38)
            }
            if open.isEmpty && !adding {
                Spacer(minLength: 0)
                Text(tasks.isEmpty ? "No tasks yet" : "All tasks complete")
                    .font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                GoogleScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(open) { row($0) }
                    }
                }
            }
        }
    }

    private func row(_ t: GoogleTask) -> some View {
        HStack(spacing: 14) {
            Button { toggle(t) } label: {
                Circle().strokeBorder(theme.m3.onSurface, lineWidth: 1.6).frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.system(size: 14)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                if let due = t.dueDate {
                    Text(Self.dueText(due)).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Self.overdue(due) ? Color(red: 0.85, green: 0.19, blue: 0.15) : theme.m3.onSurfaceVariant)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 40, alignment: .leading)
    }

    static func overdue(_ due: Date) -> Bool {
        Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: Date())
    }

    static func dueText(_ due: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(due) { return "Today" }
        if cal.isDateInTomorrow(due) { return "Tomorrow" }
        if cal.isDateInYesterday(due) { return "Yesterday" }
        let sameYear = cal.isDate(due, equalTo: Date(), toGranularity: .year)
        return sameYear ? due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        : due.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

// MARK: - Google Calendar

/// Google Calendar's schedule widget: the month (wide) or today's date (narrow)
/// with a "+" pill, then each day's events as chips in their calendar's color.
struct CalendarNative: View {
    let agenda: CalendarAgenda
    let size: WidgetSize
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    private var narrow: Bool { size.w < 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GoogleHeader(title: narrow ? now.formatted(.dateTime.weekday(.abbreviated).day())
                                       : now.formatted(.dateTime.month(.wide)),
                         pill: ("plus", "New event", Self.newEvent),
                         onTitle: Self.openCalendar, compact: narrow)
            if agenda.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing planned").font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                GoogleScroll {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(agenda.days.enumerated()), id: \.element.date) { i, day in
                            if i > 0, let month = monthBreak(day.date, after: agenda.days[i - 1].date) {
                                Text(month).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                                    .padding(.top, 2)
                            }
                            dayBlock(day, first: i == 0)
                        }
                    }
                }
            }
        }
    }

    private func monthBreak(_ d: Date, after prev: Date) -> String? {
        Calendar.current.isDate(d, equalTo: prev, toGranularity: .month) ? nil : d.formatted(.dateTime.month(.wide))
    }

    @ViewBuilder private func dayBlock(_ day: CalendarAgenda.Day, first: Bool) -> some View {
        if narrow {
            VStack(alignment: .leading, spacing: 4) {
                // The header already names today.
                if !(first && Calendar.current.isDateInToday(day.date)) {
                    Text(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                }
                ForEach(day.events) { chip($0) }
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                dateBadge(day.date).frame(width: 32)
                VStack(spacing: 4) { ForEach(day.events) { chip($0) } }
            }
        }
    }

    private func dateBadge(_ d: Date) -> some View {
        let today = Calendar.current.isDateInToday(d)
        return VStack(spacing: 0) {
            Text(d.formatted(.dateTime.weekday(today ? .narrow : .abbreviated))).font(.system(size: 10.5, weight: .medium))
            Text(d.formatted(.dateTime.day())).font(.system(size: 15, weight: .medium))
        }
        .foregroundStyle(today ? theme.m3.onPrimary : theme.m3.onSurfaceVariant)
        .padding(.vertical, 5)
        .frame(width: 32)
        .background { if today { Capsule().fill(theme.m3.primary) } }
    }

    private func chip(_ e: EventRow) -> some View {
        let ink: Color = e.color.luminance > 0.62 ? .black.opacity(0.85) : .white
        return VStack(alignment: .leading, spacing: 1) {
            Text(e.title.isEmpty ? "(No title)" : e.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            if !e.allDay {
                Text(timeText(e) + (e.location.map { "  ·  \($0)" } ?? ""))
                    .font(.system(size: 11.5)).opacity(0.9).lineLimit(1)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 10).padding(.vertical, e.allDay ? 5 : 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(e.color))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { Self.openCalendar() }
    }

    private func timeText(_ e: EventRow) -> String {
        let f = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(e.start.formatted(f)) – \(e.end.formatted(f))"
    }

    static func newEvent() {
        NSWorkspace.shared.open(URL(string: "https://calendar.google.com/calendar/r/eventedit")!)
    }

    static func openCalendar() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}
