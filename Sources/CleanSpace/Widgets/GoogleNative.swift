import SwiftUI
import AppKit

// The look of Google's own home-screen widgets (Material 3 Expressive, 2025–26):
// one dynamic-color surface with large corners, a quiet title at the top left,
// a pill action at the top right, and content laid straight on the surface.

extension WidgetKind {
    /// Widgets drawn like their app's official widget, with no shared card chrome.
    var nativeLook: Bool {
        switch self {
        case .mail, .tasks, .calendar, .drive, .clock, .keep, .nowPlaying, .weather, .reminders,
             .todo, .notes, .inbox, .system: true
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
    /// False holds the content still (clipped at the bottom), e.g. while editing.
    var scrolls = true
    @ViewBuilder var content: Content
    @Environment(\.isEditingWidgets) private var editing

    var body: some View {
        Group {
            if scrolls && !editing {
                ScrollView(.vertical, showsIndicators: false) { content }
            } else {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
            }
        }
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
                AppLogo(brand: .gmail, size: 20)
            }
            if snapshot.messages.isEmpty {
                Spacer(minLength: 0)
                Text("No new mail in Primary")
                    .font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                FillingList(snapshot.messages, scrolls: true) { m in card(m) }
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
            GoogleHeader(title: size.w < 4 ? "Tasks" : "My Tasks", caret: size.w >= 4,
                         pill: ("plus", "Add a task", { adding.toggle(); focused = adding }),
                         onTitle: { NSWorkspace.shared.open(URL(string: "https://tasks.google.com/")!) },
                         compact: size.w < 4) { AppLogo(brand: .googleTasks, size: 20) }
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
                         onTitle: Self.openCalendar, compact: narrow) { AppLogo(brand: .googleCalendar, size: 20) }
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

// MARK: - Google Drive

/// Drive's widget: a search bar with the Drive logo, then suggested files as
/// cards with their type's icon and color.
struct DriveNative: View {
    let snapshot: DriveSnapshot
    let size: WidgetSize
    var now = Date()
    @Environment(\.widgetTheme) private var theme


    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    AppLogo(brand: .googleDrive, size: 20)
                    Text(size.w >= 4 ? "Search in Drive" : "Drive")
                        .font(.system(size: 14)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Capsule().fill(theme.m3.surfaceContainerHigh))
                .contentShape(Capsule())
                .onTapGesture { Self.open("https://drive.google.com/drive/search") }
                if size.w >= 4 { GooglePill(symbol: "plus", help: "New document", action: { Self.open("https://docs.google.com/document/create") }) }
            }
            if size.w >= 4 {
                Text("Suggested").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
            if snapshot.files.isEmpty {
                Text("No recent files").font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let columns = GridFill.columns(width: geo.size.width, minItem: 150)
                    GoogleScroll {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                            ForEach(snapshot.files) { card($0) }
                        }
                    }
                }
            }
            if size.h >= 4, let s = snapshot.storage, let limit = s.limit {
                Spacer(minLength: 0)
                Text("\(Self.bytes(s.used)) of \(Self.bytes(limit)) used")
                    .font(.system(size: 11.5)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
        }
    }

    private func card(_ f: DriveFile) -> some View {
        let color = Color(hex: f.kind.hex) ?? theme.m3.primary
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                color.opacity(theme.isLight ? 0.12 : 0.25)
                Image(systemName: f.kind.symbol).font(.system(size: size.h >= 4 ? 30 : 22)).foregroundStyle(color)
            }
            .frame(height: size.h >= 4 ? 50 : 34)
            HStack(spacing: 6) {
                Image(systemName: f.kind.symbol).font(.system(size: 11)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 0) {
                    Text(f.name).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                    if let m = f.modified, size.h >= 4 {
                        Text(m.formatted(.relative(presentation: .named))).font(.system(size: 10.5))
                            .foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.m3.surfaceContainerHigh)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { if let l = f.webViewLink { Self.open(l) } }
    }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
}

// MARK: - Clock

/// The clock with its app's logo and the place it shows, above the time.
struct ClockNative: View {
    let date: Date
    let zone: TimeZone
    let title: String?
    let size: WidgetSize
    let face: AnyView
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                AppLogo(brand: .clock, size: 18)
                Text(title ?? "Clock").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                Spacer(minLength: 4)
            }
            face
        }
    }
}

// MARK: - Google Keep

@MainActor
final class KeepStore: ObservableObject {
    static let shared = KeepStore()
    enum Problem: Equatable { case needsAccess, apiOff, notAvailable, other(String) }
    @Published private(set) var notes: [KeepNote]?
    @Published private(set) var problem: Problem?
    private var timer: Timer?
    private var viewers = 0
    static let scope = "https://www.googleapis.com/auth/keep"

    func attach() {
        viewers += 1
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func detach() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func refresh() {
        let account = GoogleAccount.shared
        guard account.isSignedIn else { notes = nil; problem = nil; return }
        // Google never offers the Keep scope on its consent screen, so unless a grant
        // already includes it there is nothing to ask for.
        guard account.grantedScopes?.contains(Self.scope) == true else { problem = .notAvailable; return }
        Task {
            do {
                notes = try await KeepAPI.notes()
                problem = nil
            } catch GoogleError.http(let code, let body) {
                Log.app.error("keep \(code): \(body.prefix(300), privacy: .public)")
                if body.contains("has not been used") || body.contains("is disabled") { problem = .apiOff }
                else if code == 403 && body.contains("insufficient") { problem = .needsAccess }
                else if code == 403 || code == 400 { problem = .notAvailable }
                else { problem = .other("Keep answered with error \(code)") }
            } catch {
                problem = .other(error.localizedDescription)
            }
        }
    }
}

struct KeepWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var store = KeepStore.shared
    @ObservedObject private var account = GoogleAccount.shared
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GoogleHeader(title: "Keep", pill: ("plus", "New note", { KeepNative.open("https://keep.google.com/#home") }),
                         onTitle: { KeepNative.open("https://keep.google.com/") }, compact: widget.size.design.w < 4) {
                AppLogo(brand: .googleKeep, size: 20)
            }
            if !account.isSignedIn {
                GoogleSignInPrompt(what: "your notes", compact: widget.size.design.h <= 2)
            } else if let problem = store.problem {
                message(problem)
            } else if let notes = store.notes {
                KeepNative(notes: notes, size: widget.size.design)
            } else {
                KeepNative(notes: KeepNative.sample, size: widget.size.design).redacted(reason: .placeholder)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.attach() }
        .onDisappear { store.detach() }
        .onChange(of: account.status) { _, _ in store.refresh() }
    }

    @ViewBuilder private func message(_ p: KeepStore.Problem) -> some View {
        switch p {
        case .needsAccess:
            WidgetEmptyState(symbol: "lock.open", title: "Allow CleanSpace to see your Keep notes",
                             actionTitle: "Allow…", action: account.signIn)
        case .apiOff:
            WidgetEmptyState(symbol: "switch.2", title: "Turn on the Keep API in your Google Cloud project",
                             actionTitle: "Open", action: { KeepNative.open("https://console.cloud.google.com/apis/library/keep.googleapis.com") })
        case .notAvailable:
            WidgetEmptyState(symbol: "exclamationmark.triangle",
                             title: "Google only lets Workspace organizations read Keep notes through its API",
                             actionTitle: "Open Keep", action: { KeepNative.open("https://keep.google.com/") })
        case .other(let m):
            WidgetEmptyState(symbol: "wifi.exclamationmark", title: m, actionTitle: "Retry", action: store.refresh)
        }
    }
}

/// Keep's widget: note cards, each with its title and text or checklist.
struct KeepNative: View {
    let notes: [KeepNote]
    let size: WidgetSize
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        if notes.isEmpty {
            Text("No notes yet").font(.system(size: 13)).foregroundStyle(theme.m3.onSurfaceVariant)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                let columns = GridFill.columns(width: geo.size.width, minItem: 150)
                GoogleScroll {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(0..<columns, id: \.self) { col in
                            VStack(spacing: 8) {
                                ForEach(Array(notes.enumerated()).filter { $0.offset % columns == col }, id: \.element.id) { card($0.element) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func card(_ n: KeepNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = n.title, !t.isEmpty {
                Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.m3.onSurface).lineLimit(2)
            }
            if n.items.isEmpty {
                if !n.text.isEmpty {
                    Text(n.text).font(.system(size: 12)).foregroundStyle(theme.m3.onSurface.opacity(0.85))
                        .lineLimit(size.h >= 4 ? 6 : 3)
                }
            } else {
                ForEach(Array(n.items.prefix(5).enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: item.checked ? "checkmark.square" : "square").font(.system(size: 11))
                        Text(item.text).font(.system(size: 12)).strikethrough(item.checked).lineLimit(1)
                    }
                    .foregroundStyle(theme.m3.onSurface.opacity(item.checked ? 0.5 : 0.85))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.m3.surfaceContainerHigh))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.m3.outlineVariant.opacity(0.25)))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if let l = n.link { NSWorkspace.shared.open(l) } }
    }

    static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    static let sample: [KeepNote] = [
        KeepNote(name: "notes/1", title: "Groceries", body: .init(list: .init(listItems: [
            .init(text: .init(text: "Oat milk"), checked: false), .init(text: .init(text: "Coffee"), checked: false),
            .init(text: .init(text: "Bread"), checked: true)]))),
        KeepNote(name: "notes/2", title: "Gift ideas", body: .init(text: .init(text: "Noise-cancelling headphones, a good book, concert tickets"))),
        KeepNote(name: "notes/3", title: "Wi-Fi at the studio", body: .init(text: .init(text: "Ask Dana for the password"))),
    ]
}

// MARK: - States (signed out, errors, permissions)

/// The app's logo and name over a state message, when the widget copies the app's look;
/// the kit's header otherwise.
struct StateHeader: View {
    let brand: AppBrand
    let title: String
    let symbol: String
    @Environment(\.nativeLook) private var native
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        if native {
            HStack(spacing: 8) {
                AppLogo(brand: brand, size: 20)
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                Spacer(minLength: 0)
            }
            .frame(height: 32)
        } else {
            M3Header(title: title, symbol: symbol)
        }
    }
}

/// A filled capsule, as Google's and Apple's widgets draw their one button.
struct NativeButton: View {
    let title: String
    var filled = true
    let action: () -> Void
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                .foregroundStyle(filled ? theme.m3.onPrimary : theme.m3.primary)
                .padding(.horizontal, 14).frame(height: 30)
                .background(Capsule().fill(filled ? theme.m3.primary : theme.m3.surfaceContainerHigh))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A quiet centered message: a plain glyph, a line or two, one button.
struct NativeMessage: View {
    let symbol: String
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 22, weight: .regular)).foregroundStyle(theme.m3.onSurfaceVariant)
                Text(title).font(.system(size: 12)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action { NativeButton(title: actionTitle, action: action).padding(.top, 2) }
            }
            VStack(spacing: 6) {
                Text(title).font(.system(size: 12)).foregroundStyle(theme.m3.onSurfaceVariant)
                    .multilineTextAlignment(.center).lineLimit(2)
                if let actionTitle, let action { NativeButton(title: actionTitle, action: action) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
