import SwiftUI

struct MenuBarContent: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cleaner: DesktopCleaner
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var license: LicenseManager
    @State private var finderIconsVisible = FinderDesktopIcons.areVisible

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CleanSpace").font(.headline)
                Spacer()
                LicenseBadge(status: license.status)
            }

            Toggle("CleanSpace desktop", isOn: $settings.desktopLayerEnabled)
            Toggle("Finder desktop icons", isOn: Binding(
                get: { finderIconsVisible },
                set: { finderIconsVisible = $0; FinderDesktopIcons.setVisible($0) }))

            Divider()

            Button {
                let result = cleaner.cleanDesktop()
                state.inbox.refresh()
                NSLog("CleanSpace filed \(result.moves.count) items")
            } label: { Label("Clean Desktop Now", systemImage: "wand.and.stars") }
            .disabled(!license.isUnlocked)

            if cleaner.lastResult != nil {
                Button { cleaner.undoLast() } label: { Label("Undo Last Clean", systemImage: "arrow.uturn.backward") }
            }

            if !store.workspaces.isEmpty {
                Divider()
                Text("Workspaces").font(.caption).foregroundStyle(.secondary)
                ForEach(store.workspaces) { ws in
                    Button { WorkspaceLauncher.activate(ws) } label: {
                        Label(ws.name, systemImage: ws.symbol)
                    }
                }
            }

            Divider()
            HStack {
                SettingsLink { Text("Settings…") }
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
