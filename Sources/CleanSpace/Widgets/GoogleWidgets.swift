import AppKit
import SwiftUI

// MARK: - Stores

/// Loading state shared by the Google widgets.
enum GoogleLoad<T: Equatable>: Equatable {
    case signedOut
    case loading
    case ready(T)
    case failed(String)
}

/// Google Tasks from the default list, refreshed every few minutes while shown.
@MainActor
final class GoogleTasksStore: ObservableObject {
    static let shared = GoogleTasksStore()
    @Published private(set) var load: GoogleLoad<[GoogleTask]> = .loading
    private var timer: Timer?
    private var viewers = 0

    func attach() {
        viewers += 1
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func detach() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func refresh() {
        guard GoogleAccount.shared.isSignedIn else { load = .signedOut; return }
        Task {
            do { load = .ready(try await TasksAPI.list()) } catch GoogleError.signedOut { load = .signedOut } catch {
                if case .ready = load { return }
                load = .failed(error.localizedDescription)
            }
        }
    }

    /// Checks a task off right away, then tells Google; undone if Google refuses.
    func toggle(_ task: GoogleTask) {
        guard case .ready(var tasks) = load, let i = tasks.firstIndex(of: task) else { return }
        let done = !task.done
        tasks[i].status = done ? "completed" : "needsAction"
        load = .ready(TasksAPI.sorted(tasks))
        Task {
            do { try await TasksAPI.setDone(task, done) } catch { refresh() }
        }
    }

    func add(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        Task {
            try? await TasksAPI.add(t)
            refresh()
        }
    }
}

struct DriveSnapshot: Equatable {
    var files: [DriveFile]
    var storage: DriveStorage?
}

@MainActor
final class DriveStore: ObservableObject {
    static let shared = DriveStore()
    @Published private(set) var load: GoogleLoad<DriveSnapshot> = .loading
    private var timer: Timer?
    private var viewers = 0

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
        guard GoogleAccount.shared.isSignedIn else { load = .signedOut; return }
        Task {
            do {
                let files = try await DriveAPI.recent()
                let storage = try? await DriveAPI.storage()
                load = .ready(DriveSnapshot(files: files, storage: storage))
            } catch GoogleError.signedOut { load = .signedOut } catch {
                if case .ready = load { return }
                load = .failed(error.localizedDescription)
            }
        }
    }
}

// MARK: - Sign-in prompt

/// What a Google widget shows before the account is connected.
struct GoogleSignInPrompt: View {
    let what: String
    let compact: Bool
    @ObservedObject private var account = GoogleAccount.shared
    @EnvironmentObject private var state: AppState

    var body: some View {
        switch account.status {
        case .notConfigured:
            WidgetEmptyState(symbol: "person.crop.circle.badge.plus", title: compact ? "Connect Google" : "Connect your Google account to see \(what)",
                             actionTitle: "Set Up", action: { SettingsRouter.shared.pane = .account; state.openSettings() })
        case .signingIn:
            WidgetEmptyState(symbol: "hourglass", title: "Finish signing in in your browser")
        case .failed(let message):
            WidgetEmptyState(symbol: "exclamationmark.triangle", title: message, actionTitle: "Try Again", action: account.signIn)
        default:
            WidgetEmptyState(symbol: "person.crop.circle.badge.plus", title: compact ? "Sign in" : "Sign in with Google to see \(what)",
                             actionTitle: "Sign In", action: account.signIn)
        }
    }
}

// MARK: - Google Tasks

struct GoogleTasksWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var store = GoogleTasksStore.shared
    @ObservedObject private var account = GoogleAccount.shared
    @Environment(\.widgetTheme) private var theme
    @Environment(\.nativeLook) private var native

    private var compact: Bool { widget.size.design.h <= 2 && widget.size.design.w <= 2 }

    var body: some View {
        Group {
            switch store.load {
            case .signedOut:
                VStack(alignment: .leading) {
                    StateHeader(brand: .googleTasks, title: "Tasks", symbol: "checkmark.circle")
                    GoogleSignInPrompt(what: "your tasks", compact: compact)
                }
            case .loading:
                if native {
                    GoogleTasksNative(tasks: GoogleTasksWidget.sample, size: widget.size.design).redacted(reason: .placeholder)
                } else {
                    list(GoogleTasksWidget.sample).redacted(reason: .placeholder)
                }
            case .failed(let message):
                VStack(alignment: .leading) {
                    StateHeader(brand: .googleTasks, title: "Tasks", symbol: "checkmark.circle")
                    WidgetEmptyState(symbol: "wifi.exclamationmark", title: message, actionTitle: "Retry", action: store.refresh)
                }
            case .ready(let tasks):
                if native {
                    GoogleTasksNative(tasks: tasks, size: widget.size.design, toggle: store.toggle, add: store.add)
                } else {
                    list(tasks)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.attach() }
        .onDisappear { store.detach() }
        .onChange(of: account.status) { _, _ in store.refresh() }
    }

    private func list(_ tasks: [GoogleTask]) -> some View {
        let open = tasks.filter { !$0.done }
        let done = tasks.count - open.count
        let shown = Array(tasks.prefix(12))
        return VStack(alignment: .leading, spacing: 8) {
            M3Header(title: "Tasks", symbol: "checkmark.circle") {
                if !tasks.isEmpty { ProgressBadge(done: done, total: tasks.count) }
            }
            if tasks.isEmpty || open.isEmpty {
                ListDoneState(allDone: !tasks.isEmpty, compact: compact)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, task in
                            ChecklistRow(title: task.title, detail: detail(task), detailColor: overdue(task) ? .red : nil,
                                         checked: task.done, first: i == 0, last: i == shown.count - 1) {
                                store.toggle(task)
                            }
                        }
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            }
            if !compact {
                Spacer(minLength: 0)
                AddRow(prompt: "Add a task") { store.add($0) }
            }
        }
    }

    private func overdue(_ t: GoogleTask) -> Bool {
        guard !t.done, let due = t.dueDate else { return false }
        return Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: Date())
    }

    private func detail(_ t: GoogleTask) -> String {
        guard !t.done, let due = t.dueDate else { return "" }
        if Calendar.current.isDateInToday(due) { return "Today" }
        if Calendar.current.isDateInTomorrow(due) { return "Tomorrow" }
        // Show the year when it isn't this one, so "11 Oct" next year isn't read as overdue.
        let sameYear = Calendar.current.isDate(due, equalTo: Date(), toGranularity: .year)
        return sameYear ? due.formatted(.dateTime.day().month(.abbreviated))
                        : due.formatted(.dateTime.day().month(.abbreviated).year())
    }

    static let sample = [
        GoogleTask(id: "1", title: "Review the sprint board", status: "needsAction"),
        GoogleTask(id: "2", title: "Send the deck to Dana", status: "needsAction"),
        GoogleTask(id: "3", title: "Book the offsite room", status: "completed"),
    ]
}

// MARK: - Drive

struct DriveWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var store = DriveStore.shared
    @ObservedObject private var account = GoogleAccount.shared
    @Environment(\.widgetTheme) private var theme
    @Environment(\.nativeLook) private var native

    private var compact: Bool { widget.size.design.h <= 2 && widget.size.design.w <= 2 }

    var body: some View {
        Group {
            switch store.load {
            case .signedOut:
                VStack(alignment: .leading) {
                    if native { StateHeader(brand: .googleDrive, title: "Drive", symbol: "externaldrive") } else { header(nil) }
                    GoogleSignInPrompt(what: "your recent files", compact: compact)
                }
            case .loading:
                if native {
                    DriveNative(snapshot: DriveWidget.sample, size: widget.size.design).redacted(reason: .placeholder)
                } else {
                    content(DriveWidget.sample).redacted(reason: .placeholder)
                }
            case .failed(let message):
                VStack(alignment: .leading) {
                    if native { StateHeader(brand: .googleDrive, title: "Drive", symbol: "externaldrive") } else { header(nil) }
                    WidgetEmptyState(symbol: "wifi.exclamationmark", title: message, actionTitle: "Retry", action: store.refresh)
                }
            case .ready(let snapshot):
                if native { DriveNative(snapshot: snapshot, size: widget.size.design) } else { content(snapshot) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.attach() }
        .onDisappear { store.detach() }
        .onChange(of: account.status) { _, _ in store.refresh() }
    }

    private func header(_ storage: DriveStorage?) -> some View {
        M3Header(title: "Drive", symbol: "externaldrive") {
            M3IconButton(symbol: "plus", size: 28) {
                NSWorkspace.shared.open(URL(string: "https://drive.google.com/drive/my-drive")!)
            }
            .help("Open Drive")
        }
    }

    private func content(_ s: DriveSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(s.storage)
            if let storage = s.storage, storage.limit != nil, !compact {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Storage").font(theme.type.label(12, .semibold)).foregroundStyle(theme.m3.onSurface)
                        Spacer()
                        Text("\(bytes(storage.used)) of \(bytes(storage.limit ?? 0))")
                            .font(theme.type.body(11, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                    }
                    M3WavyBar(progress: storage.fraction, height: 6, wavy: false, color: theme.m3.primary,
                              track: theme.m3.surfaceContainerHighest)
                }
            }
            if s.files.isEmpty {
                WidgetEmptyState(symbol: "doc", title: "No recent files")
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach((1...min(6, s.files.count)).reversed(), id: \.self) { n in
                        VStack(spacing: 2) {
                            ForEach(Array(s.files.prefix(n).enumerated()), id: \.element.id) { i, f in
                                fileRow(f).m3Row(first: i == 0, last: i == n - 1)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func fileRow(_ f: DriveFile) -> some View {
        Button {
            if let link = f.webViewLink, let url = URL(string: link) { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: f.kind.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: f.kind.hex)!))
                VStack(alignment: .leading, spacing: 1) {
                    Text(f.name).font(theme.type.label(13, .semibold)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                    if !compact {
                        Text(subtitle(f)).font(theme.type.body(11)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func subtitle(_ f: DriveFile) -> String {
        guard let d = f.modified else { return f.kind.name }
        return "\(f.kind.name) · \(MailRead.age(d))"
    }

    private func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static let sample = DriveSnapshot(files: [
        DriveFile(id: "1", name: "Quarterly Report", mimeType: "application/vnd.google-apps.document"),
        DriveFile(id: "2", name: "Budget Q4", mimeType: "application/vnd.google-apps.spreadsheet"),
        DriveFile(id: "3", name: "Launch Slides", mimeType: "application/vnd.google-apps.presentation"),
    ], storage: DriveStorage(used: 142_000_000_000, limit: 2_000_000_000_000))
}
