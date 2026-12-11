import SwiftUI
import AppKit

// MARK: - Pure helpers (unit-tested)

enum DueText {
    enum Urgency { case overdue, today, later, none }

    /// "Overdue · 2 days", "Today 14:00", "Tomorrow", "Fri 12 Dec".
    static func describe(_ due: Date?, hasTime: Bool = true, now: Date = Date(),
                         calendar: Calendar = .current) -> (text: String, urgency: Urgency) {
        guard let due else { return ("", .none) }
        let time = hasTime ? " " + due.formatted(date: .omitted, time: .shortened) : ""
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: due)
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        if days < 0 || (hasTime && due < now && days == 0) {
            let ago = -days
            return (ago <= 0 ? "Overdue" : ago == 1 ? "Overdue · yesterday" : "Overdue · \(ago) days", .overdue)
        }
        if days == 0 { return ("Today" + time, .today) }
        if days == 1 { return ("Tomorrow" + time, .later) }
        if days < 7 { return (due.formatted(.dateTime.weekday(.wide)) + time, .later) }
        return (due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), .later)
    }
}

struct TodoItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var done = false
}

enum TodoList {
    static func decode(_ json: String?) -> [TodoItem] {
        guard let data = json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TodoItem].self, from: data)) ?? []
    }

    static func encode(_ items: [TodoItem]) -> String {
        String(decoding: (try? JSONEncoder().encode(items)) ?? Data(), as: UTF8.self)
    }

    /// Open items first (in the order added), then the done ones.
    static func ordered(_ items: [TodoItem], hideDone: Bool) -> [TodoItem] {
        let open = items.filter { !$0.done }
        return hideDone ? open : open + items.filter(\.done)
    }
}

// MARK: - Shared checklist pieces

/// "3 left" with a ring that fills as things get done.
struct ProgressBadge: View {
    let done: Int
    let total: Int
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            M3WavyRing(progress: total > 0 ? Double(done) / Double(total) : 0, lineWidth: 4, wavy: false,
                       track: theme.m3.onSecondaryContainer.opacity(0.18))
                .frame(width: 16, height: 16)
                .animation(.spring(duration: 0.4), value: done)
            Text(total - done == 0 ? "Done" : "\(total - done) left")
                .font(theme.type.label(12, .bold)).monospacedDigit()
        }
        .foregroundStyle(theme.m3.onSecondaryContainer)
        .padding(.leading, 5).padding(.trailing, 10).padding(.vertical, 4)
        .background(Capsule().fill(theme.m3.secondaryContainer))
        .fixedSize()
    }
}

/// Material's expressive checkbox: an outlined circle that pops into a filled cookie.
struct CheckCircle: View {
    let checked: Bool
    var color: Color?
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let c = color ?? theme.m3.primary
        ZStack {
            if checked {
                ExpressiveShape(kind: .cookie9).fill(c)
                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(theme.m3.onPrimary)
            } else {
                Circle().strokeBorder(c.opacity(0.8), lineWidth: 2).padding(1)
            }
        }
        .frame(width: 20, height: 20)
        .neonGlow(checked ? c : .clear, radius: 4)
        .scaleEffect(checked ? 1.08 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.5), value: checked)
    }
}

/// A row of a connected checklist.
struct ChecklistRow: View {
    let title: String
    var detail: String = ""
    var detailColor: Color?
    var color: Color?
    let checked: Bool
    var first = true
    var last = true
    let toggle: () -> Void
    var delete: (() -> Void)?
    @State private var hovering = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: toggle) { CheckCircle(checked: checked, color: color) }
                .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(theme.type.body(13, .medium))
                    .strikethrough(checked, color: theme.m3.onSurfaceVariant)
                    .foregroundStyle(checked ? theme.m3.onSurfaceVariant : theme.m3.onSurface)
                    .lineLimit(2)
                if !detail.isEmpty {
                    Text(detail).font(theme.type.label(11, .semibold)).foregroundStyle(detailColor ?? theme.m3.onSurfaceVariant)
                }
            }
            Spacer(minLength: 0)
            if hovering, let delete {
                Button(action: delete) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(theme.m3.onSurfaceVariant).help("Delete")
            }
        }
        .m3Row(first: first, last: last, fill: checked ? theme.m3.surfaceContainer : hovering ? theme.m3.surfaceContainerHigh : nil)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(checked ? "Mark as Not Done" : "Mark as Done", action: toggle)
            if let delete { Button("Delete", role: .destructive, action: delete) }
        }
    }
}

/// The "add" line at the bottom of a list: a tonal pill with a filled plus.
struct AddRow: View {
    let prompt: String
    let add: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "plus").font(.system(size: 11, weight: .heavy)).foregroundStyle(theme.m3.onPrimary)
                .frame(width: 22, height: 22)
                .background(ExpressiveShape(kind: .cookie6).fill(theme.m3.primary))
                .neonGlow(theme.m3.primary, radius: 3)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(theme.type.body(13, .medium))
                .foregroundStyle(theme.m3.onSurface)
                .focused($focused)
                .onSubmit {
                    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    add(title)
                    text = ""
                    focused = true
                }
        }
        .padding(.vertical, 6)
        .padding(.leading, 6).padding(.trailing, 12)
        .background(Capsule().fill(focused ? theme.m3.primaryContainer : theme.m3.surfaceContainerHigh))
        .animation(.easeOut(duration: 0.2), value: focused)
    }
}

/// An empty list said nicely: a seal when everything's done, a nudge when it's new.
struct ListDoneState: View {
    let allDone: Bool
    var compact = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: allDone ? "checkmark" : "sparkles")
                .font(.system(size: compact ? 18 : 24, weight: .heavy))
                .foregroundStyle(theme.m3.onTertiaryContainer)
                .frame(width: compact ? 48 : 64, height: compact ? 48 : 64)
                .background(ExpressiveShape(kind: .sunny).fill(theme.m3.tertiaryContainer))
                .neonGlow(theme.m3.tertiary, radius: 6)
            Text(allDone ? "All done" : "Nothing here yet").font(theme.type.title(14)).foregroundStyle(theme.m3.onSurface)
            if !compact {
                Text(allDone ? "Enjoy the free time." : "Add your first one below.")
                    .font(theme.type.body(11)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Note

struct NotesWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore
    @Environment(\.nativeLook) private var native

    var body: some View {
        if native {
            NoteNative(text: home.binding(widget.id, "text"), size: widget.size.design,
                       fontSize: CGFloat(Double(widget.string("fontSize", "14")) ?? 14),
                       handwritten: widget.string("hand") == "1")
        } else {
        NoteContent(text: home.binding(widget.id, "text"), size: widget.size.design,
                    fontSize: CGFloat(Double(widget.string("fontSize", "14")) ?? 14),
                    handwritten: widget.string("hand") == "1")
        }
    }
}

/// A sticky note: a colored edge and your words.
struct NoteContent: View {
    @Binding var text: String
    let size: WidgetSize
    var fontSize: CGFloat = 14
    var handwritten = false
    @Environment(\.widgetTheme) private var theme

    private var font: Font {
        handwritten ? .custom("Noteworthy", size: fontSize + 3) : .system(size: fontSize, weight: .medium, design: theme.type.design)
    }

    var body: some View {
        HStack(spacing: 10) {
            // An expressive wavy margin, standing up.
            GeometryReader { geo in
                WavyLine(amplitude: 2.5, wavelength: 14)
                    .stroke(theme.m3.primary, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .frame(width: geo.size.height, height: 8)
                    .rotationEffect(.degrees(90))
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(width: 8)
            .neonGlow(theme.m3.primary, radius: 4)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(font)
                    .foregroundStyle(theme.m3.onSurface)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .black.opacity(0.15), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
                if text.isEmpty {
                    Text(size == .small.design ? "Jot it down…" : "Jot down a thought, a number, a plan…")
                        .font(font)
                        .foregroundStyle(theme.m3.onSurfaceVariant.opacity(0.7))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
        }
    }

}

// MARK: - To-Do

struct TodoWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore

    private var items: [TodoItem] { TodoList.decode(widget.config["items"]) }
    @Environment(\.nativeLook) private var native

    var body: some View {
        if native {
            TodoNative(title: widget.string("title", "To-Do").isEmpty ? "To-Do" : widget.string("title", "To-Do"),
                       items: items, hideDone: widget.bool("hideDone", false), size: widget.size.design,
                       toggle: toggle, delete: delete, add: add, clearDone: clearDone)
        } else {
        TodoContent(title: widget.string("title", "To-Do").isEmpty ? "To-Do" : widget.string("title", "To-Do"),
                    items: items, hideDone: widget.bool("hideDone", false),
                    toggle: toggle, delete: delete, add: add, clearDone: clearDone)
        }
    }

    private func save(_ items: [TodoItem]) { home.set(widget.id, "items", TodoList.encode(items)) }

    private func toggle(_ id: UUID) {
        var list = items
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].done.toggle() }
        withAnimation(.spring(duration: 0.35)) { save(list) }
    }

    private func delete(_ id: UUID) { withAnimation { save(items.filter { $0.id != id }) } }
    private func add(_ title: String) { withAnimation { save(items + [TodoItem(title: title)]) } }
    private func clearDone() { withAnimation { save(items.filter { !$0.done }) } }
}

struct TodoContent: View {
    @Environment(\.widgetTheme) private var theme
    let title: String
    let items: [TodoItem]
    var hideDone = false
    var toggle: (UUID) -> Void = { _ in }
    var delete: (UUID) -> Void = { _ in }
    var add: (String) -> Void = { _ in }
    var clearDone: () -> Void = {}

    var body: some View {
        let done = items.filter(\.done).count
        let visible = TodoList.ordered(items, hideDone: hideDone)
        VStack(alignment: .leading, spacing: 9) {
            M3Header(title: title, symbol: "checkmark") {
                if !items.isEmpty { ProgressBadge(done: done, total: items.count) }
            }
            if visible.isEmpty {
                ListDoneState(allDone: !items.isEmpty)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { i, item in
                            ChecklistRow(title: item.title, checked: item.done,
                                         first: i == 0, last: i == visible.count - 1,
                                         toggle: { toggle(item.id) }, delete: { delete(item.id) })
                        }
                        if done > 0 && !hideDone {
                            Button("Clear \(done) done", action: clearDone)
                                .buttonStyle(.plain).font(theme.type.label(11, .semibold))
                                .foregroundStyle(theme.m3.primary).padding(.top, 6).padding(.leading, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .black.opacity(0.15), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            }
            AddRow(prompt: "Add a task", add: add)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Reminders

struct RemindersWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var service = EventService.shared
    /// Ticked a moment ago: shown checked for a beat before it leaves the list.
    @State private var completing: Set<String> = []
    @Environment(\.nativeLook) private var native

    var body: some View {
        if native && service.hasReminders {
            RemindersNative(reminders: service.reminders, size: widget.size.design, completing: completing, complete: complete)
                .task { service.refreshStatus(); service.refreshReminders() }
        } else {
            classic
        }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 9) {
            M3Header(title: "Reminders", symbol: "list.bullet") {
                if service.hasReminders, !service.reminders.isEmpty {
                    M3Chip(text: "\(service.reminders.count)", tonal: true)
                }
            }
            if !service.hasReminders {
                AccessPrompt(text: "See and complete your reminders, including iCloud and Exchange lists.",
                             denied: EventAccess(service.reminderAccess) == .denied) { Task { await service.requestReminders() } }
            } else {
                RemindersList(reminders: service.reminders, completing: completing, complete: complete)
                if widget.bool("add", true) {
                    AddRow(prompt: "New reminder") { service.addReminder($0) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            service.refreshStatus()
            service.refreshReminders()
        }
    }

    private func complete(_ id: String) {
        withAnimation { _ = completing.insert(id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            withAnimation(.easeOut) { service.complete(id) }
            completing.remove(id)
        }
    }
}

struct RemindersList: View {
    @Environment(\.widgetTheme) private var theme
    let reminders: [ReminderRow]
    var completing: Set<String> = []
    var now = Date()
    var complete: (String) -> Void = { _ in }

    var body: some View {
        if reminders.isEmpty {
            ListDoneState(allDone: true)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(reminders.enumerated()), id: \.element.id) { i, reminder in
                        let due = DueText.describe(reminder.due, hasTime: reminder.hasTime, now: now)
                        ChecklistRow(title: reminder.title, detail: due.text,
                                     detailColor: due.urgency == .overdue ? overdue : due.urgency == .today ? theme.m3.tertiary : nil,
                                     color: reminder.color, checked: completing.contains(reminder.id),
                                     first: i == 0, last: i == reminders.count - 1,
                                     toggle: { complete(reminder.id) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .black.opacity(0.15), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    private var overdue: Color { theme.m3.isDark ? Color(red: 1, green: 0.55, blue: 0.5) : Color(red: 0.73, green: 0.1, blue: 0.1) }
}

struct AccessPrompt: View {
    let text: String
    var denied = false
    var settingsPane = "Privacy_Reminders"
    let request: () -> Void
    var body: some View {
        if denied {
            M3EmptyState(symbol: "lock.fill", title: "Access is off in System Settings.",
                         actionTitle: "Open Settings", action: { EventService.openPrivacySettings(settingsPane) })
        } else {
            M3EmptyState(symbol: "checklist", title: text, actionTitle: "Allow Access…", action: request)
        }
    }
}
