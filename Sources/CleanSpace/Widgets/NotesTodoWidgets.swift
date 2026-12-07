import SwiftUI

struct NotesWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        let text = home.binding(widget.id, "text")
        TextEditor(text: text)
            .font(.system(size: CGFloat(Double(widget.string("fontSize", "14")) ?? 14)))
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .overlay(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text("Write something…")
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
    }
}

struct TodoItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var done = false
}

struct TodoWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore
    @State private var newTitle = ""

    private var items: [TodoItem] {
        guard let data = widget.config["items"]?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TodoItem].self, from: data)) ?? []
    }

    private func save(_ items: [TodoItem]) {
        let data = (try? JSONEncoder().encode(items)) ?? Data()
        home.set(widget.id, "items", String(decoding: data, as: UTF8.self))
    }

    var body: some View {
        let all = items
        let visible = widget.bool("hideDone", false) ? all.filter { !$0.done } : all
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: widget.string("title", "To-Do").isEmpty ? "To-Do" : widget.string("title", "To-Do"),
                         systemImage: "checkmark.circle") {
                Text("\(all.filter { !$0.done }.count)").font(.headline)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Button { toggle(item.id) } label: {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.done ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.plain)
                            Text(item.title)
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? .secondary : .primary)
                        }
                        .contextMenu {
                            Button("Delete", role: .destructive) { save(items.filter { $0.id != item.id }) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            HStack {
                TextField("Add a task", text: $newTitle)
                    .textFieldStyle(.plain)
                    .onSubmit(add)
                if all.contains(where: \.done) {
                    Button("Clear done") { save(items.filter { !$0.done }) }
                        .buttonStyle(.borderless).font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        save(items + [TodoItem(title: title)])
        newTitle = ""
    }

    private func toggle(_ id: UUID) {
        var list = items
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].done.toggle() }
        save(list)
    }
}
