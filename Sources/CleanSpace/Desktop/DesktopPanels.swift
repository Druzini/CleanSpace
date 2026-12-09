import SwiftUI
import AppKit

// MARK: - Workspaces

struct WorkspacesPanel: View {
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var state: AppState
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        GlassPanel(title: "Workspaces", systemImage: "square.stack.3d.up.fill",
                   accessory: AnyView(M3IconButton(symbol: "plus", size: 28) { state.openSettings() }.help("New Workspace"))) {
            if store.workspaces.isEmpty {
                EmptyHint(text: "Create a workspace in Settings to launch a set of apps in one click.")
            } else {
                let list = store.workspaces
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 4)], spacing: 4) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, workspace in
                        Button { WorkspaceLauncher.activate(workspace) } label: { tile(workspace, index: i, count: list.count) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Activate") { WorkspaceLauncher.activate(workspace) }
                                Button("Save Current Window Layout") {
                                    WorkspaceLauncher.captureLayout(of: workspace.id, in: store)
                                }
                                if !workspace.windows.isEmpty {
                                    Button("Forget Window Layout") {
                                        if let i = store.workspaces.firstIndex(where: { $0.id == workspace.id }) {
                                            store.workspaces[i].windows = []
                                        }
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    /// A tonal tile in the workspace's own color family, its symbol in a cookie.
    private func tile(_ workspace: Workspace, index: Int, count: Int) -> some View {
        let scheme = MaterialScheme(seed: workspace.color.swiftUI, dark: theme.m3.isDark)
        return VStack(alignment: .leading, spacing: 4) {
            Image(systemName: workspace.symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(scheme.onPrimary)
                .frame(width: 36, height: 36)
                .background(ExpressiveShape(kind: .pick(index)).fill(scheme.primary))
                .neonGlow(scheme.primary, radius: 5)
            Spacer(minLength: 4)
            Text(workspace.name).font(theme.type.title(14)).foregroundStyle(scheme.onPrimaryContainer).lineLimit(1)
            HStack(spacing: 4) {
                Text("\(workspace.apps.count) apps")
                if !workspace.windows.isEmpty {
                    Image(systemName: "macwindow.on.rectangle").help("\(workspace.windows.count) saved windows")
                }
                if !workspace.tabs.isEmpty {
                    Image(systemName: "globe").help("Saved browser tabs")
                }
            }
            .font(theme.type.label(11, .medium)).foregroundStyle(scheme.onPrimaryContainer.opacity(0.75))
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .background(UnevenRoundedRectangle(cornerRadii: .grid(index, count: count), style: .continuous)
            .fill(scheme.primaryContainer))
        .contentShape(Rectangle())
    }
}

// MARK: - Recent apps & files

struct RecentsPanel: View {
    @EnvironmentObject private var recents: RecentItemsProvider
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        GlassPanel(title: "Recent", systemImage: "clock.arrow.circlepath") {
            if !recents.apps.isEmpty {
                // Apps as a strip of tonal tiles, big corners only at the ends; as many as fit.
                let all = Array(recents.apps.prefix(7))
                ViewThatFits(in: .horizontal) {
                    ForEach((1...all.count).reversed(), id: \.self) { n in appStrip(Array(all.prefix(n))) }
                }
            }
            if recents.files.isEmpty {
                EmptyHint(text: "Files you open will appear here.")
            } else {
                FileList(items: Array(recents.files.prefix(8)))
            }
        }
    }
}

extension RecentsPanel {
    fileprivate func appStrip(_ apps: [AppItem]) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                Button { NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) } label: {
                    Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: 34, height: 34)
                        .padding(6)
                        .frame(minWidth: 46, maxWidth: .infinity)
                        .background(UnevenRoundedRectangle(cornerRadii: .connected(first: i == 0, last: i == apps.count - 1).sideways,
                                                           style: .continuous).fill(theme.m3.surfaceContainerHighest))
                }
                .buttonStyle(.plain)
                .help(app.name)
            }
        }
    }
}

// MARK: - Inbox tray

struct InboxPanel: View {
    @EnvironmentObject private var inbox: InboxMonitor
    @EnvironmentObject private var cleaner: DesktopCleaner
    @Environment(\.nativeLook) private var native

    var body: some View {
        if native {
            InboxNative(items: inbox.items, filed: cleaner.lastResult?.moves.count,
                        clean: { cleaner.cleanDesktop(); inbox.refresh() }, undo: { cleaner.undoLast() })
        } else {
            classic
        }
    }

    private var classic: some View {
        GlassPanel(title: "Inbox", systemImage: "tray.and.arrow.down",
                   accessory: AnyView(cleanButton)) {
            if inbox.items.isEmpty {
                M3EmptyState(symbol: "tray.fill", title: "All clear. New files from Desktop and Downloads land here.", compact: true)
            } else {
                FileList(items: Array(inbox.items.prefix(10)), showSource: true)
            }
            if let last = cleaner.lastResult {
                HStack {
                    M3Chip(text: "Filed \(last.moves.count) items", symbol: "checkmark", tonal: true)
                    Spacer()
                    M3Button(title: "Undo", symbol: "arrow.uturn.backward") { cleaner.undoLast() }
                }
            }
        }
    }

    private var cleanButton: some View {
        M3Button(title: "Clean Now", symbol: "wand.and.stars", filled: true) {
            cleaner.cleanDesktop()
            inbox.refresh()
        }
        .fixedSize()
    }
}

// MARK: - Shared rows

/// Files as a connected list that fades out where it runs past the bottom.
struct FileList: View {
    let items: [FileItem]
    var showSource = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                FileRow(item: item, showSource: showSource, first: i == 0, last: i == items.count - 1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .black.opacity(0.1), location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}

struct FileRow: View {
    let item: FileItem
    var showSource = false
    var first = true
    var last = true
    @State private var hovering = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(theme.type.body(13, .medium)).foregroundStyle(theme.m3.onSurface)
                    .lineLimit(1).truncationMode(.middle)
                Text(showSource ? item.sourceLabel : item.date.formatted(.relative(presentation: .named)))
                    .font(theme.type.body(11)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .m3Row(first: first, last: last, fill: hovering ? theme.m3.surfaceContainerHigh : nil)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
    }
}

struct EmptyHint: View {
    let text: String
    @Environment(\.widgetTheme) private var theme
    var body: some View {
        Text(text).font(theme.type.body(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.m3.surfaceContainerHigh))
    }
}
