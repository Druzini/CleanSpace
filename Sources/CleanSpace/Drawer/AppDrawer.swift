import SwiftUI

struct AppEntry: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let category: String
    var bundleID: String? = nil
    var id: String { path }
}

/// Every installed app, grouped by its App Store category.
@MainActor
final class AppCatalog: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []

    func reload() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppCatalog.scan() }.value
            apps = found
        }
    }

    nonisolated static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", "\(home)/Applications"]
        var seen = Set<String>()
        var result: [AppEntry] = []

        func add(_ path: String, utilityHint: Bool) {
            guard let bundle = Bundle(path: path) else { return }
            let key = bundle.bundleIdentifier ?? path
            guard seen.insert(key).inserted else { return }
            let info = bundle.infoDictionary ?? [:]
            // Web apps installed from Chrome ("Install app") live in ~/Applications/Chrome Apps.
            let isChromeApp = bundle.bundleIdentifier?.hasPrefix("com.google.Chrome.app.") == true
                || path.contains("/Chrome Apps")
            let category = isChromeApp ? "Chrome Apps"
                : (info["LSApplicationCategoryType"] as? String).map(categoryName) ?? (utilityHint ? "Utilities" : "Other")
            result.append(AppEntry(path: path, name: DockOrdering.displayName(path), category: category,
                                   bundleID: bundle.bundleIdentifier))
        }

        for root in roots {
            let items = (try? fm.contentsOfDirectory(atPath: root)) ?? []
            for item in items where !item.hasPrefix(".") {
                let path = "\(root)/\(item)"
                if item.hasSuffix(".app") {
                    add(path, utilityHint: root.hasSuffix("Utilities"))
                } else if root == "/Applications" || root == "\(home)/Applications", item != "Utilities" {
                    // One level of folders, e.g. /Applications/Microsoft Office/… or ~/Applications/Chrome Apps/…
                    for sub in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where sub.hasSuffix(".app") {
                        add("\(path)/\(sub)", utilityHint: false)
                    }
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// "public.app-category.developer-tools" → "Developer Tools"
    nonisolated static func categoryName(_ type: String) -> String {
        let raw = type.replacingOccurrences(of: "public.app-category.", with: "")
        if raw.hasSuffix("-games") || raw == "games" { return "Games" }
        return raw.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }
}

/// Full-screen overlay listing all apps. Opens from the Dock's grid button.
@MainActor
final class AppDrawerController {
    private let state: AppState
    private var panel: DrawerPanel?
    private var resignObserver: NSObjectProtocol?

    init(state: AppState) {
        self.state = state
    }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        if state.catalog.apps.isEmpty { state.catalog.reload() }
        let screen = NSScreen.screens.first?.frame ?? .zero
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(screen, display: false)
        // Fresh view each time so search and scroll start clean.
        panel.contentView = NSHostingView(rootView: AppDrawerView { [weak self] in self?.hide() }.injecting(state))
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 },
                                             completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    private func makePanel() -> DrawerPanel {
        let panel = DrawerPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.onCancel = { [weak self] in self?.hide() }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.hide() } }
        return panel
    }
}

private final class DrawerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

struct AppDrawerView: View {
    let close: () -> Void

    @EnvironmentObject private var catalog: AppCatalog
    @EnvironmentObject private var dock: DockModel
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filtered: [AppEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return catalog.apps }
        return catalog.apps
            .filter { $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(q.lowercased()), bp = b.name.lowercased().hasPrefix(q.lowercased())
                return ap != bp ? ap : a.name < b.name
            }
    }

    private var sections: [(String, [AppEntry])] {
        let grouped = Dictionary(grouping: catalog.apps, by: \.category)
        return grouped.keys.sorted { a, b in
            a == "Other" ? false : b == "Other" ? true : a < b
        }.map { ($0, grouped[$0]!) }
    }

    var body: some View {
        ZStack {
            VisualEffect(material: .fullScreenUI).ignoresSafeArea()
            Color.black.opacity(0.25).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)

            VStack(spacing: 24) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search apps", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onSubmit { if let first = filtered.first { launch(first) } }
                }
                .font(.title3)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(width: 420)
                .background(.white.opacity(0.12), in: Capsule())

                ScrollView {
                    if query.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 28) {
                            ForEach(sections, id: \.0) { title, apps in
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(title).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                                        .padding(.leading, 8)
                                    grid(apps)
                                }
                            }
                        }
                    } else if filtered.isEmpty {
                        Text("No apps match “\(query)”").foregroundStyle(.secondary).padding(.top, 40)
                    } else {
                        grid(filtered)
                    }
                }
                .scrollIndicators(.never)
                .frame(maxWidth: 1100)
            }
            .padding(.top, 70)
            .padding(.bottom, 40)
            .padding(.horizontal, 40)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { searchFocused = true }
    }

    private func grid(_ apps: [AppEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 18) {
            ForEach(apps) { app in
                AppTile(app: app, pinned: dock.isPinned(app.path)) { launch(app) }
                    .contextMenu {
                        if dock.isPinned(app.path) {
                            Button("Remove from Dock") { dock.unpin(app.path) }
                        } else {
                            Button("Add to Dock") { dock.pin(app.path) }
                        }
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                            close()
                        }
                    }
            }
        }
    }

    private func launch(_ app: AppEntry) {
        dock.open(app.path)
        close()
    }
}

private struct AppTile: View {
    let app: AppEntry
    let pinned: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable().interpolation(.high)
                    .frame(width: 64, height: 64)
                    .scaleEffect(hovering ? 1.08 : 1)
                Text(app.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: 104, height: 100)
            .background(hovering ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
