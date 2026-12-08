import SwiftUI
import AppKit

// MARK: - Workspaces

struct WorkspacesPanel: View {
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var state: AppState

    var body: some View {
        GlassPanel(title: "Workspaces", systemImage: "square.stack.3d.up",
                   accessory: AnyView(Button { state.openSettings() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless))) {
            if store.workspaces.isEmpty {
                EmptyHint(text: "Create a workspace in Settings to launch a set of apps in one click.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                    ForEach(store.workspaces) { workspace in
                        Button { WorkspaceLauncher.activate(workspace) } label: {
                            // A tile filled with the workspace's own color, white type on top.
                            let color = workspace.color.swiftUI
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: workspace.symbol)
                                    .font(.title2.weight(.semibold))
                                Spacer(minLength: 0)
                                Text(workspace.name).font(.subheadline.weight(.bold)).lineLimit(1)
                                HStack(spacing: 4) {
                                    Text("\(workspace.apps.count) apps")
                                    if !workspace.windows.isEmpty {
                                        Image(systemName: "macwindow.on.rectangle")
                                            .help("\(workspace.windows.count) saved windows")
                                    }
                                }
                                .font(.caption).opacity(0.85)
                            }
                            .foregroundStyle(.white)
                            .padding(12)
                            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
                            .background(LinearGradient(colors: [color, color.mixed(with: .black, by: 0.35)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: color.opacity(0.35), radius: 6, y: 3)
                            .neonGlow(color, radius: 5)
                        }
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
}

// MARK: - Recent apps & files

struct RecentsPanel: View {
    @EnvironmentObject private var recents: RecentItemsProvider

    var body: some View {
        GlassPanel(title: "Recent", systemImage: "clock.arrow.circlepath") {
            if !recents.apps.isEmpty {
                HStack(spacing: 10) {
                    ForEach(recents.apps.prefix(7)) { app in
                        Button { NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) } label: {
                            Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: 40, height: 40)
                                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                        }
                        .buttonStyle(.plain)
                        .help(app.name)
                    }
                }
                Divider()
            }
            if recents.files.isEmpty {
                EmptyHint(text: "Files you open will appear here.")
            } else {
                ForEach(recents.files.prefix(8)) { FileRow(item: $0) }
            }
        }
    }
}

// MARK: - Inbox tray

struct InboxPanel: View {
    @EnvironmentObject private var inbox: InboxMonitor
    @EnvironmentObject private var cleaner: DesktopCleaner

    var body: some View {
        GlassPanel(title: "Inbox", systemImage: "tray.and.arrow.down",
                   accessory: AnyView(cleanButton)) {
            if inbox.items.isEmpty {
                EmptyHint(text: "All clear. New files from Desktop and Downloads land here.")
            } else {
                ForEach(inbox.items.prefix(10)) { FileRow(item: $0, showSource: true) }
            }
            if let last = cleaner.lastResult {
                HStack {
                    Text("Filed \(last.moves.count) items").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") { cleaner.undoLast() }.controlSize(.small)
                }
            }
        }
    }

    private var cleanButton: some View {
        Button {
            cleaner.cleanDesktop()
            inbox.refresh()
        } label: {
            Label("Clean Now", systemImage: "wand.and.stars")
        }
        .controlSize(.small)
    }
}

// MARK: - Shared rows

struct FileRow: View {
    let item: FileItem
    var showSource = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(showSource ? item.sourceLabel : item.date.formatted(.relative(presentation: .named)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }
}
