import SwiftUI

struct MenuBarContent: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cleaner: DesktopCleaner
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var license: LicenseManager
    @EnvironmentObject private var takeover: SystemTakeover
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var styles: StyleStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CleanSpace").font(.headline)
                Spacer()
                LicenseBadge(status: license.status)
            }

            Text("Style").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) {
                ForEach(styles.styles) { style in
                    Button { state.applyStyle(style.id) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: style.symbol).font(.title3)
                            Text(style.name).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(style.id == styles.activeID ? style.accent.opacity(0.3) : Color.secondary.opacity(0.1),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            Divider()

            Toggle("Home screen", isOn: $settings.desktopLayerEnabled)
            Toggle("Take over Dock & desktop", isOn: Binding(
                get: { takeover.isEnabled },
                set: { $0 ? takeover.enable() : takeover.disable() }))
                .help("Off puts the macOS Dock and Finder icons back")
            if takeover.isEnabled || settings.desktopLayerEnabled {
                Button { state.restoreMac() } label: { Label("Restore macOS", systemImage: "arrow.uturn.backward") }
                    .help("The macOS Dock, desktop and wallpaper return. CleanSpace stays here in the menu bar.")
            } else {
                Button {
                    settings.desktopLayerEnabled = true
                    takeover.enable()
                } label: { Label("Bring CleanSpace Back", systemImage: "sparkles") }
            }

            Divider()

            Button { state.openCommandBar() } label: { Label("Search… (\(HotKeyChoice.current.label))", systemImage: "magnifyingglass") }
            Button { state.openDrawer() } label: { Label("All Apps", systemImage: "square.grid.3x3") }
            Button { home.isEditing = true } label: { Label("Edit Home Screen", systemImage: "square.grid.2x2") }
            Button {
                cleaner.cleanDesktop()
                state.inbox.refresh()
            } label: { Label("Clean Desktop Now", systemImage: "wand.and.stars") }
            .disabled(!license.isUnlocked)
            if cleaner.lastResult != nil {
                Button { cleaner.undoLast() } label: { Label("Undo Last Clean", systemImage: "arrow.uturn.backward") }
            }

            if !store.workspaces.isEmpty {
                Divider()
                Text("Workspaces").font(.caption).foregroundStyle(.secondary)
                ForEach(store.workspaces) { ws in
                    Button { WorkspaceLauncher.activate(ws) } label: { Label(ws.name, systemImage: ws.symbol) }
                }
            }

            Divider()
            HStack {
                Button("Settings…") { state.openSettings() }
                Button("Setup…") { state.runSetup() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280)
    }
}

struct LicenseBadge: View {
    let status: LicenseManager.Status
    var body: some View {
        switch status {
        case .licensed: Text("Pro").badgeStyle(.green)
        case .trial(let days): Text("Trial · \(days)d").badgeStyle(.orange)
        case .expired: Text("Expired").badgeStyle(.red)
        }
    }
}

private extension Text {
    func badgeStyle(_ color: Color) -> some View {
        self.font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.2), in: Capsule())
            .foregroundStyle(color)
    }
}
