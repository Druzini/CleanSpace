import SwiftUI

/// What the window shows; shared with the panel so Esc can go back a step.
@MainActor
final class AppDrawerModel: ObservableObject {
    @Published var query = ""
    @Published var folder: String?

    /// Esc: clears the search, then leaves the folder. False when there's nothing to leave.
    func back() -> Bool {
        if !query.isEmpty { query = ""; return true }
        if folder != nil { folder = nil; return true }
        return false
    }
}

/// All apps in a small window above the Dock: recent ones, then folders. Opens from the
/// Dock's grid button; Esc or clicking away closes it.
@MainActor
final class AppDrawerController {
    private let state: AppState
    private var panel: DrawerPanel?
    private var resignObserver: NSObjectProtocol?
    var anchorY: () -> CGFloat = { 120 }
    var onVisibilityChange: (Bool) -> Void = { _ in }

    init(state: AppState) {
        self.state = state
    }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        state.catalog.reload()   // new apps, and what was used last
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Fresh view each time so it starts clean.
        let model = AppDrawerModel()
        panel.onCancel = { [weak self] in if !model.back() { self?.hide() } }
        let (host, size) = StylePickerController.measured(
            AppDrawerView(model: model) { [weak self] in self?.hide() }.injecting(state))
        panel.contentView = host
        if let screen = NSScreen.screens.first {
            panel.setFrame(StylePickerController.frame(size: size, anchor: anchorY(), mouse: NSEvent.mouseLocation,
                                                       screen: screen.frame), display: false)
        }
        onVisibilityChange(true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        onVisibilityChange(false)
    }

    private func makePanel() -> DrawerPanel {
        let panel = DrawerPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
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
    @ObservedObject var model: AppDrawerModel
    let close: () -> Void

    @EnvironmentObject private var catalog: AppCatalog
    @EnvironmentObject private var dock: DockModel
    @FocusState private var searchFocused: Bool

    static let perRow = 7, perPage = 28
    static let width: CGFloat = 600, contentHeight: CGFloat = 372

    private var query: String { model.query.trimmingCharacters(in: .whitespaces) }
    private var found: [AppEntry] { AppFolders.search(catalog.apps, query) }
    private var folders: [AppFolder] { AppFolders.make(catalog.apps) }
    private var openFolder: AppFolder? { folders.first { $0.name == model.folder } }

    var body: some View {
        VStack(spacing: 12) {
            search
            Group {
                if !query.isEmpty {
                    if found.isEmpty {
                        Text("No apps match “\(query)”").foregroundStyle(.secondary)
                    } else {
                        AppPages(apps: found) { tile($0) }.id(query)
                    }
                } else if let folder = openFolder {
                    AppPages(apps: folder.apps) { tile($0) }.id(folder.name)
                } else {
                    overview
                }
            }
            .frame(height: Self.contentHeight)
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(width: Self.width)
        .background(VisualEffect(material: .hudWindow).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .onAppear { searchFocused = true }
    }

    private var search: some View {
        HStack(spacing: 8) {
            if let folder = openFolder, query.isEmpty {
                Button { _ = model.back() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                        Text(folder.name).font(.system(size: 14, weight: .semibold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("All folders")
                Divider().frame(height: 16)
            }
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search apps", text: $model.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { if !query.isEmpty, let first = found.first { launch(first) } }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var overview: some View {
        VStack(spacing: 0) {
            let recent = AppFolders.recent(catalog.apps, inDock: Set(dock.pinnedItems.map(\.path)), count: Self.perRow)
            if !recent.isEmpty {
                HStack(spacing: 0) {
                    ForEach(recent) { tile($0) }
                    Spacer(minLength: 0)
                }
                Divider().padding(.horizontal, 8).padding(.vertical, 10)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: AppFolders.columns), spacing: 12) {
                ForEach(folders) { folder in
                    FolderTile(folder: folder, open: { model.folder = folder.name }, launch: launch)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func tile(_ app: AppEntry) -> some View {
        AppTile(app: app) { launch(app) }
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

    private func launch(_ app: AppEntry) {
        dock.open(app.path)
        close()
    }
}

/// Apps in whole pages, turned sideways: nothing is ever cut off mid-row.
private struct AppPages<Tile: View>: View {
    let apps: [AppEntry]
    @ViewBuilder let tile: (AppEntry) -> Tile
    @State private var page: Int? = 0

    var body: some View {
        let pages = AppFolders.pages(apps, size: AppDrawerView.perPage)
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, apps in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: AppDrawerView.perRow), spacing: 0) {
                            ForEach(apps) { tile($0) }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                        .containerRelativeFrame(.horizontal)
                        .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.never)
            if pages.count > 1 {
                HStack(spacing: 2) {
                    turn("chevron.left", by: -1, count: pages.count)
                    ForEach(pages.indices, id: \.self) { i in
                        Button { go(i) } label: {
                            Circle().fill(.white.opacity(i == (page ?? 0) ? 0.9 : 0.3)).frame(width: 7, height: 7)
                                .frame(width: 16, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(i + 1)")
                    }
                    turn("chevron.right", by: 1, count: pages.count)
                }
                .frame(height: 20)
            }
        }
    }

    private func go(_ index: Int) { withAnimation(.snappy(duration: 0.28)) { page = index } }

    private func turn(_ symbol: String, by delta: Int, count: Int) -> some View {
        let target = (page ?? 0) + delta
        return Button { go(target) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target < 0 || target >= count)
        .opacity(target < 0 || target >= count ? 0.25 : 0.8)
        .accessibilityLabel(delta < 0 ? "Previous page" : "Next page")
    }
}

/// A closed folder: its icons open their app; the small cluster and the rest open the folder.
private struct FolderTile: View {
    let folder: AppFolder
    let open: () -> Void
    let launch: (AppEntry) -> Void
    @State private var hovering = false

    var body: some View {
        let front = folder.front
        let direct = Array(front.prefix(front.count > 4 ? 3 : 4))
        let rest = Array(front.dropFirst(direct.count).prefix(4))
        VStack(spacing: 5) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 4), count: 2), spacing: 4) {
                ForEach(direct) { app in
                    Button { launch(app) } label: { AppIcon(path: app.path, size: 38) }
                        .buttonStyle(.plain)
                        .help(app.name)
                }
                if !rest.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(17), spacing: 2), count: 2), spacing: 2) {
                        ForEach(rest) { AppIcon(path: $0.path, size: 17) }
                    }
                    .frame(width: 38, height: 38)
                }
            }
            .frame(width: 98, height: 98, alignment: .center)
            .background(.white.opacity(hovering ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text(folder.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open \(folder.name)", open)
    }
}

private struct AppIcon: View {
    let path: String
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable().interpolation(.high).frame(width: size, height: size)
    }
}

private struct AppTile: View {
    let app: AppEntry
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                AppIcon(path: app.path, size: 48)
                Text(app.name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 4)
            }
            .frame(width: 80, height: 82)
            .background(hovering ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(app.name)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
