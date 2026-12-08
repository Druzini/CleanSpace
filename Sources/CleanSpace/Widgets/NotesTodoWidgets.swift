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
        HStack(spacing: 5) {
            Text(total - done == 0 ? "Done" : "\(total - done) left")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
            ZStack {
                Circle().stroke(theme.hue.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: total > 0 ? Double(done) / Double(total) : 0)
                    .stroke(theme.hue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.4), value: done)
                    .neonGlow(radius: 3)
            }
            .frame(width: 15, height: 15)
        }
    }
}

/// A round checkbox in the widget's color; ticking it plays a short pop.
struct CheckCircle: View {
    let checked: Bool
    var color: Color?
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let c = color ?? theme.hue
        ZStack {
            Circle().strokeBorder(checked ? c : c.opacity(0.55), lineWidth: 1.6)
            if checked {
                Circle().fill(c).padding(0.5)
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 17, height: 17)
        .neonGlow(checked ? c : .clear, radius: 4)
        .animation(.spring(duration: 0.3, bounce: 0.5), value: checked)
    }
}

struct ChecklistRow: View {
    let title: String
    var detail: String = ""
    var detailColor: Color = .secondary
    var color: Color?
    let checked: Bool
    let toggle: () -> Void
    var delete: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Button(action: toggle) { CheckCircle(checked: checked, color: color) }
                .buttonStyle(.plain)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout)
                    .strikethrough(checked, color: .secondary)
                    .foregroundStyle(checked ? .secondary : .primary)
                    .lineLimit(2)
                if !detail.isEmpty {
                    Text(detail).font(.caption2.weight(.medium)).foregroundStyle(detailColor)
                }
            }
            Spacer(minLength: 0)
            if hovering, let delete {
                Button(action: delete) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(.tertiary).help("Delete")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(checked ? "Mark as Not Done" : "Mark as Done", action: toggle)
            if let delete { Button("Delete", role: .destructive, action: delete) }
        }
    }
}

/// The "add" line at the bottom of a list.
struct AddRow: View {
    let prompt: String
    let add: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "plus.circle.fill").font(.system(size: 17)).foregroundStyle(theme.ink)
                .neonGlow(radius: 3)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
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
        .padding(.horizontal, 8)
        .background(.primary.opacity(focused ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// An empty list said nicely: a seal when everything's done, a nudge when it's new.
struct ListDoneState: View {
    let allDone: Bool
    var compact = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: allDone ? "checkmark.seal.fill" : "sparkles")
                .font(.system(size: compact ? 24 : 32))
                .foregroundStyle(theme.hue.gradient)
                .neonGlow(radius: 6)
            Text(allDone ? "All done" : "Nothing here yet").font(.callout.weight(.semibold))
            if !compact {
                Text(allDone ? "Enjoy the free time." : "Add your first one below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Note

struct NotesWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        NoteContent(text: home.binding(widget.id, "text"), size: widget.size,
                    fontSize: CGFloat(Double(widget.string("fontSize", "14")) ?? 14),
                    handwritten: widget.string("hand") == "1")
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
        handwritten ? .custom("Noteworthy", size: fontSize + 3) : .system(size: fontSize, design: theme.font)
    }

    var body: some View {
        HStack(spacing: 10) {
            Capsule().fill(theme.hue.gradient).frame(width: 3.5).neonGlow(radius: 4)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(font)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                if text.isEmpty {
                    Text(size == .small ? "Jot it down…" : "Jot down a thought, a number, a plan…")
                        .font(font)
                        .foregroundStyle(.tertiary)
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

    var body: some View {
        TodoContent(title: widget.string("title", "To-Do").isEmpty ? "To-Do" : widget.string("title", "To-Do"),
                    items: items, hideDone: widget.bool("hideDone", false),
                    toggle: toggle, delete: delete, add: add, clearDone: clearDone)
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
            WidgetHeader(title: title, systemImage: "checkmark.circle.fill") {
                if !items.isEmpty { ProgressBadge(done: done, total: items.count) }
            }
            if visible.isEmpty {
                ListDoneState(allDone: !items.isEmpty)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(visible) { item in
                            ChecklistRow(title: item.title, checked: item.done,
                                         toggle: { toggle(item.id) }, delete: { delete(item.id) })
                        }
                        if done > 0 && !hideDone {
                            Button("Clear \(done) done", action: clearDone)
                                .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            WidgetHeader(title: "Reminders", systemImage: "list.bullet.circle.fill") {
                if service.hasReminders, !service.reminders.isEmpty {
                    Text("\(service.reminders.count)").font(.headline).foregroundStyle(.secondary)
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
    let reminders: [ReminderRow]
    var completing: Set<String> = []
    var now = Date()
    var complete: (String) -> Void = { _ in }

    var body: some View {
        if reminders.isEmpty {
            ListDoneState(allDone: true)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(reminders) { reminder in
                        let due = DueText.describe(reminder.due, hasTime: reminder.hasTime, now: now)
                        ChecklistRow(title: reminder.title, detail: due.text,
                                     detailColor: due.urgency == .overdue ? .red : due.urgency == .today ? .orange : .secondary,
                                     color: reminder.color, checked: completing.contains(reminder.id),
                                     toggle: { complete(reminder.id) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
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
            WidgetEmptyState(symbol: "checklist", title: text, actionTitle: "Allow Access…", action: request)
        }
    }
}
