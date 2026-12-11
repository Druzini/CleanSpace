import AppKit
import SwiftUI

/// CleanSpace's mark: a sparkle on a soft blue-violet tile, like an app icon.
struct CleanSpaceMark: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.27, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "#5B8CFF")!, Color(hex: "#8A5CF6")!],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "sparkle").font(.system(size: s * 0.56, weight: .bold)).foregroundStyle(.white)
                Image(systemName: "sparkle").font(.system(size: s * 0.22, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .offset(x: s * 0.24, y: -s * 0.22)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        // AppLogo scales Mac icons up; the mark has no margin to make up for.
        .scaleEffect(0.8)
    }
}

/// Logo, title, an optional count and an optional pill: the header every native widget shares.
struct NativeHeader: View {
    let brand: AppBrand
    let title: String
    var count: String? = nil
    var pill: (symbol: String, help: String, action: () -> Void)? = nil
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            AppLogo(brand: brand, size: 20)
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                .layoutPriority(1)
            if let count { Text(count).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurfaceVariant) }
            Spacer(minLength: 4)
            if let pill { GooglePill(symbol: pill.symbol, help: pill.help, compact: true, action: pill.action) }
        }
        .frame(height: 32)
    }
}

// MARK: - To-Do

struct TodoNative: View {
    let title: String
    let items: [TodoItem]
    var hideDone = false
    var size: WidgetSize = .medium
    var toggle: (UUID) -> Void = { _ in }
    var delete: (UUID) -> Void = { _ in }
    var add: (String) -> Void = { _ in }
    var clearDone: () -> Void = {}
    @State private var adding = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let open = items.filter { !$0.done }.count
        let visible = TodoList.ordered(items, hideDone: hideDone)
        VStack(alignment: .leading, spacing: 6) {
            NativeHeader(brand: .cleanSpace, title: title, count: open > 0 ? "\(open)" : nil,
                         pill: ("plus", "Add a task", { adding.toggle(); focused = adding }))
            if adding {
                HStack(spacing: 10) {
                    Circle().strokeBorder(theme.m3.primary, lineWidth: 1.5).frame(width: 18, height: 18)
                    TextField("New task", text: $draft).textFieldStyle(.plain).font(.system(size: 13))
                        .focused($focused)
                        .onSubmit {
                            let t = draft.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { add(t) }
                            draft = ""
                        }
                        .onExitCommand { adding = false; draft = "" }
                }
                .padding(.vertical, 6)
            }
            if visible.isEmpty && !adding {
                NativeMessage(symbol: items.isEmpty ? "checklist" : "checkmark.circle",
                              title: items.isEmpty ? "Nothing here yet" : "All done",
                              actionTitle: items.isEmpty ? "Add a task" : nil,
                              action: items.isEmpty ? { adding = true; focused = true } : nil)
            } else {
                GoogleScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { item in row(item) }
                        let done = items.count - open
                        if done > 0 && !hideDone {
                            Button("Clear \(done) completed", action: clearDone).buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.m3.primary).padding(.top, 6)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: TodoItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { toggle(item.id) } label: {
                ZStack {
                    Circle().strokeBorder(item.done ? theme.m3.primary : theme.m3.onSurfaceVariant.opacity(0.7), lineWidth: 1.5)
                    if item.done {
                        Circle().fill(theme.m3.primary)
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.m3.onPrimary)
                    }
                }
                .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            Text(item.title).font(.system(size: 13)).lineLimit(2)
                .foregroundStyle(item.done ? theme.m3.onSurfaceVariant : theme.m3.onSurface)
                .strikethrough(item.done)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu { Button("Delete", role: .destructive) { delete(item.id) } }
    }
}

// MARK: - Note

struct NoteNative: View {
    @Binding var text: String
    let size: WidgetSize
    var fontSize: CGFloat = 14
    var handwritten = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NativeHeader(brand: .cleanSpace, title: "Note")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(handwritten ? .custom("Noteworthy", size: fontSize + 3) : .system(size: fontSize))
                    .foregroundStyle(theme.m3.onSurface)
                    .scrollContentBackground(.hidden).scrollIndicators(.never)
                    .padding(.horizontal, -5)
                if text.isEmpty {
                    Text(size == .small.design ? "Jot it down…" : "Jot down a thought, a number, a plan…")
                        .font(.system(size: fontSize)).foregroundStyle(theme.m3.onSurfaceVariant.opacity(0.7))
                        .allowsHitTesting(false)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.m3.surfaceContainerHigh))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Inbox

/// New files on the Desktop and in Downloads, like a Finder list: real icons,
/// name, where and when; Clean Now files them away.
struct InboxNative: View {
    let items: [FileItem]
    var filed: Int? = nil
    var clean: () -> Void = {}
    var undo: () -> Void = {}
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AppLogo(brand: .finder, size: 20)
                Text("Inbox").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                if !items.isEmpty { Text("\(items.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurfaceVariant) }
                Spacer(minLength: 4)
                if !items.isEmpty { NativeButton(title: "Clean Now", action: clean) }
            }
            .frame(height: 32)
            if items.isEmpty {
                NativeMessage(symbol: "tray", title: "All clear. New files on the Desktop and in Downloads land here.")
            } else {
                GoogleScroll {
                    VStack(spacing: 6) {
                        ForEach(items.prefix(12)) { row($0) }
                    }
                }
            }
            if let filed {
                HStack {
                    Text("Filed \(filed) items").font(.system(size: 12)).foregroundStyle(theme.m3.onSurfaceVariant)
                    Spacer()
                    NativeButton(title: "Undo", filled: false, action: undo)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: FileItem) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                    .lineLimit(1).truncationMode(.middle)
                Text("\(item.sourceLabel) · \(item.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
                    .font(.system(size: 11)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.m3.surfaceContainerHigh))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
    }
}

// MARK: - System

/// The Mac's readings like Apple's Batteries widget: rings with a symbol inside
/// and the value under them; the busiest apps below when there's room.
struct SystemNative: View {
    let snapshot: SystemSnapshot
    let size: WidgetSize
    var shows = SystemShows()
    @Environment(\.widgetTheme) private var theme

    private struct Reading: Identifiable {
        let id: String, value: Double, text: String, symbol: String, color: Color
    }

    private var readings: [Reading] {
        var list: [Reading] = []
        let green = Color(hex: "#34C759")!, red = Color(hex: "#FF3B30")!
        if shows.cpu { list.append(.init(id: "CPU", value: snapshot.cpu, text: SystemFormat.percent(snapshot.cpu), symbol: "cpu", color: Color(hex: "#0A84FF")!)) }
        if shows.memory {
            list.append(.init(id: "Memory", value: snapshot.memoryFraction, text: SystemFormat.percent(snapshot.memoryFraction),
                              symbol: "memorychip", color: snapshot.pressure == .normal ? Color(hex: "#BF5AF2")! : red))
        }
        if shows.disk { list.append(.init(id: "Disk", value: snapshot.diskFraction, text: SystemFormat.percent(snapshot.diskFraction), symbol: "internaldrive", color: Color(hex: "#FF9F0A")!)) }
        if shows.battery, let b = snapshot.battery {
            let low = !b.charging && !b.onPower && b.percent <= 20
            list.append(.init(id: "Battery", value: Double(b.percent) / 100, text: "\(b.percent)%",
                              symbol: b.charging ? "bolt.fill" : "battery.100", color: low ? red : green))
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if size.w >= 4 || size.h >= 4 {
                NativeHeader(brand: .activityMonitor, title: "System")
            } else {
                HStack(spacing: 6) {
                    AppLogo(brand: .activityMonitor, size: 16)
                    Text("System").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurface)
                }
            }
            if size.w < 4 && size.h < 4 {
                grid
            } else {
                HStack(spacing: 0) {
                    ForEach(readings) { ring($0, side: 50).frame(maxWidth: .infinity) }
                }
                if size.h >= 4 { apps }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { SystemMonitor.openActivityMonitor() }
        .help("Open Activity Monitor")
    }

    private var grid: some View {
        let items = Array(readings.prefix(4))
        return VStack(spacing: 4) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                HStack(spacing: 0) {
                    ForEach(items[i..<min(i + 2, items.count)]) { ring($0, side: 34).frame(maxWidth: .infinity) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func ring(_ r: Reading, side: CGFloat) -> some View {
        VStack(spacing: side < 40 ? 2 : 4) {
            ZStack {
                Circle().stroke(r.color.opacity(0.22), lineWidth: side * 0.11)
                Circle().trim(from: 0, to: max(0.001, min(r.value, 1)))
                    .stroke(r.color, style: StrokeStyle(lineWidth: side * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: r.value)
                Image(systemName: r.symbol).font(.system(size: side * 0.32, weight: .semibold)).foregroundStyle(theme.m3.onSurface)
            }
            .frame(width: side, height: side)
            Text(r.text).font(.system(size: side < 40 ? 11 : 12, weight: .semibold)).monospacedDigit().foregroundStyle(theme.m3.onSurface)
        }
        .help(r.id)
    }

    @ViewBuilder private var apps: some View {
        if shows.apps, !snapshot.topApps.isEmpty {
            Text("Using the most CPU").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                .padding(.top, 6)
            VStack(spacing: 6) {
                ForEach(snapshot.topApps.prefix(4)) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: SystemFormat.appBundle(of: app.path) ?? app.path))
                            .resizable().frame(width: 22, height: 22)
                        Text(app.name).font(.system(size: 13)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                        Spacer()
                        Text(SystemFormat.share(app.cpu)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                            .foregroundStyle(theme.m3.onSurfaceVariant)
                    }
                }
            }
        }
    }
}
