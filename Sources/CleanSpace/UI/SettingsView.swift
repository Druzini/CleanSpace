import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            WorkspacesSettings().tabItem { Label("Workspaces", systemImage: "square.stack.3d.up") }
            CleanupSettings().tabItem { Label("Cleanup", systemImage: "wand.and.stars") }
            LicenseSettings().tabItem { Label("License", systemImage: "key") }
        }
        .frame(width: 560, height: 420)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Toggle("Show CleanSpace desktop", isOn: $settings.desktopLayerEnabled)
            Toggle("Show clock & greeting", isOn: $settings.showClock)
            LabeledContent("Dim wallpaper") {
                Slider(value: $settings.dimWallpaper, in: 0...0.6)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Workspaces

private struct WorkspacesSettings: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var selection: Workspace.ID?

    var body: some View {
        HSplitView {
            List(selection: $selection) {
                ForEach(store.workspaces) { ws in
                    Label(ws.name, systemImage: ws.symbol).tag(ws.id)
                }
            }
            .frame(minWidth: 160)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button { addWorkspace() } label: { Image(systemName: "plus") }
                    Button { removeSelected() } label: { Image(systemName: "minus") }
                        .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless).padding(8)
            }

            if let index = store.workspaces.firstIndex(where: { $0.id == selection }) {
                WorkspaceEditor(workspace: $store.workspaces[index])
            } else {
                Text("Select or add a workspace").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func addWorkspace() {
        let ws = Workspace(name: "New Workspace")
        store.workspaces.append(ws)
        selection = ws.id
    }

    private func removeSelected() {
        store.workspaces.removeAll { $0.id == selection }
        selection = nil
    }
}

private struct WorkspaceEditor: View {
    @Binding var workspace: Workspace

    var body: some View {
        Form {
            TextField("Name", text: $workspace.name)
            TextField("SF Symbol", text: $workspace.symbol)
            Picker("Color", selection: $workspace.color) {
                ForEach(WorkspaceColor.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Toggle("Hide other apps", isOn: $workspace.hideOthers)
            Section("Apps") {
                ForEach(workspace.apps, id: \.self) { Text($0) }
                    .onDelete { workspace.apps.remove(atOffsets: $0) }
                Button("Add App…") { pickApp() }
            }
        }
        .formStyle(.grouped)
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !workspace.apps.contains(id) {
                workspace.apps.append(id)
            }
        }
    }
}

// MARK: - Cleanup

private struct CleanupSettings: View {
    @EnvironmentObject private var cleaner: DesktopCleaner

    var body: some View {
        Form {
            Section {
                LabeledContent("Files go to", value: cleaner.destinationRoot.path)
            }
            Section("Rules (first match wins)") {
                ForEach($cleaner.rules) { $rule in
                    HStack {
                        TextField("Folder", text: $rule.folder).frame(width: 130)
                        TextField("Extensions", text: Binding(
                            get: { rule.extensions.sorted().joined(separator: ", ") },
                            set: { rule.extensions = Set($0.split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                                .filter { !$0.isEmpty }) }))
                    }
                }
                .onDelete { cleaner.rules.remove(atOffsets: $0) }
                HStack {
                    Button("Add Rule") { cleaner.rules.append(CleanupRule(folder: "New", extensions: [])) }
                    Button("Reset to Defaults") { cleaner.resetRules() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - License

private struct LicenseSettings: View {
    @EnvironmentObject private var license: LicenseManager
    @State private var key = ""
    @State private var message: String?

    var body: some View {
        Form {
            LabeledContent("Status") { LicenseBadge(status: license.status) }
            if case .licensed = license.status {
                Button("Deactivate License") { license.deactivate() }
            } else {
                TextField("License key", text: $key, prompt: Text("CS-XXXX-XXXX-XXXX-XXXX"))
                Button("Activate") {
                    Task { message = await license.activate(key: key) ? "Activated. Thank you!" : "That key isn't valid." }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}
