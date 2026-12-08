import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            StylesSettings().tabItem { Label("Styles", systemImage: "paintpalette") }
            DockSettings().tabItem { Label("Dock", systemImage: "dock.rectangle") }
            WorkspacesSettings().tabItem { Label("Workspaces", systemImage: "square.stack.3d.up") }
            AccountsSettings().tabItem { Label("Accounts", systemImage: "person.crop.circle") }
            CleanupSettings().tabItem { Label("Cleanup", systemImage: "wand.and.stars") }
            LicenseSettings().tabItem { Label("License", systemImage: "key") }
            DiagnosticsSettings().tabItem { Label("Diagnostics", systemImage: "stethoscope") }
        }
        .frame(width: 680, height: 520)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        Form {
            Section("Home Screen") {
                Toggle("Show CleanSpace home screen", isOn: $settings.desktopLayerEnabled)
                Button("Edit Widgets…") { home.isEditing = true }
            }
            Section {
                Button("Run Setup Again…") { state.runSetup() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Dock

private struct DockSettings: View {
    @EnvironmentObject private var takeover: SystemTakeover
    @EnvironmentObject private var dock: DockModel

    var body: some View {
        Form {
            Section {
                Toggle("CleanSpace takes over the Dock & desktop", isOn: Binding(
                    get: { takeover.isEnabled },
                    set: { $0 ? takeover.enable() : takeover.disable() }))
                Toggle("Replace the macOS Dock", isOn: Binding(
                    get: { takeover.hideDock },
                    set: { takeover.setOptions(hideDock: $0, hideFinderIcons: takeover.hideFinderIcons) }))
                Toggle("Hide Finder desktop icons", isOn: Binding(
                    get: { takeover.hideFinderIcons },
                    set: { takeover.setOptions(hideDock: takeover.hideDock, hideFinderIcons: $0) }))
            } header: {
                Text("Takeover")
            } footer: {
                Text("Quitting CleanSpace always gives the macOS Dock and desktop icons back.")
            }

            Section("Appearance") {
                LabeledContent("Icon size") {
                    Slider(value: $dock.iconSize, in: 32...80, step: 2)
                }
                Toggle("Magnify on hover", isOn: $dock.magnify)
                Toggle("App menus beside the Dock", isOn: $dock.showsAppMenu)
                    .help("Shows the front app's menus (File, Edit…) in the free space right of the Dock. Needs Accessibility.")
            }

            Section {
                CommandShortcutPicker()
            } header: {
                Text("Command Bar")
            } footer: {
                Text("Opens search for apps, Styles, actions and the web from anywhere.")
            }

            Section("Pinned Apps") {
                ForEach(dock.pinned, id: \.self) { path in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
                        Text(DockOrdering.displayName(path))
                        Spacer()
                        Button { dock.unpin(path) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Copy Apps from macOS Dock") { dock.importFromSystemDock() }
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
            BrowserTabsSection(workspace: $workspace)
            WindowLayoutSection(workspace: $workspace)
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

private struct BrowserTabsSection: View {
    @Binding var workspace: Workspace
    @State private var working = false
    @State private var message: String?

    var body: some View {
        Section {
            if workspace.tabs.isEmpty {
                Text("No tabs saved").foregroundStyle(.secondary)
            }
            ForEach(Array(workspace.tabs.enumerated()), id: \.offset) { _, window in
                HStack(alignment: .firstTextBaseline) {
                    Text(BrowserTabs.browser(window.browser)?.name ?? window.browser)
                    Text(Self.hosts(window.urls)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    Spacer()
                    Text(window.urls.count == 1 ? "1 tab" : "\(window.urls.count) tabs")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(workspace.tabs.isEmpty ? "Save Open Tabs" : "Save Again") { save() }
                    .disabled(working)
                    .help("Save the windows and tabs open now in Chrome, Edge, Brave and Safari")
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Clear", role: .destructive) { workspace.tabs = [] }
                    .disabled(workspace.tabs.isEmpty)
            }
        } header: {
            Text("Browser Tabs")
        } footer: {
            Text("Open the pages you need for this workspace, then save. Activating it reopens them, skipping tabs that are already open. Incognito windows are never saved.")
        }
    }

    private func save() {
        working = true
        message = nil
        Task {
            let result = await BrowserTabs.captureAsync()
            working = false
            if result.windows.isEmpty {
                message = result.denied.isEmpty ? "No browser windows are open." :
                    "Allow CleanSpace to control \(result.denied.joined(separator: ", ")) in System Settings ▸ Privacy & Security ▸ Automation."
                return
            }
            workspace.tabs = result.windows
            if !result.denied.isEmpty {
                message = "Couldn't read \(result.denied.joined(separator: ", ")): allow it in Privacy & Security ▸ Automation."
            }
        }
    }

    /// "github.com, mail.google.com +3"
    static func hosts(_ urls: [URL]) -> String {
        var seen: [String] = []
        for url in urls {
            let host = (url.host ?? url.lastPathComponent).replacingOccurrences(of: "www.", with: "")
            if !seen.contains(host) { seen.append(host) }
        }
        let shown = seen.prefix(2).joined(separator: ", ")
        return seen.count > 2 ? "\(shown) +\(seen.count - 2)" : shown
    }
}

private struct WindowLayoutSection: View {
    @Binding var workspace: Workspace
    @State private var trusted = WindowManager.isTrusted

    var body: some View {
        Section {
            if !trusted {
                HStack {
                    Label("CleanSpace needs Accessibility access to move windows.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Grant Access…") { WindowManager.requestAccess() }
                }
            }

            LabeledContent("Saved windows") {
                Text(workspace.windows.isEmpty ? "None" : "\(workspace.windows.count)")
            }
            ForEach(Array(workspace.windows.enumerated()), id: \.offset) { _, snap in
                HStack {
                    Text(appName(snap.bundleID)).lineLimit(1)
                    Text(snap.title ?? "").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(Int(snap.frame.width))×\(Int(snap.frame.height))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Capture Layout") {
                    workspace.windows = WindowManager.capture(bundleIDs: workspace.apps)
                }
                .disabled(!trusted || workspace.apps.isEmpty)
                .help("Save where this workspace's apps' windows are right now")

                Button("Use Everything On Screen") {
                    let snaps = WindowManager.capture()
                    workspace.windows = snaps
                    for id in snaps.map(\.bundleID) where !workspace.apps.contains(id) {
                        workspace.apps.append(id)
                    }
                }
                .disabled(!trusted)
                .help("Add every open app to this workspace and save all window positions")

                Spacer()
                Button("Clear", role: .destructive) { workspace.windows = [] }
                    .disabled(workspace.windows.isEmpty)
            }
        } header: {
            Text("Window Layout")
        } footer: {
            Text("Arrange your windows, then capture. Activating the workspace puts them back.")
        }
        .task {
            // Accessibility can be granted while Settings is open; keep the banner current.
            while !Task.isCancelled {
                trusted = WindowManager.isTrusted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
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


private struct CommandShortcutPicker: View {
    @State private var choice = HotKeyChoice.current
    @State private var taken = !GlobalHotKey.shared.isRegistered

    var body: some View {
        Picker("Shortcut", selection: $choice) {
            ForEach(HotKeyChoice.allCases) { Text($0.label).tag($0) }
        }
        .onChange(of: choice) { _, new in
            HotKeyChoice.current = new
            taken = !GlobalHotKey.shared.register(new)
        }
        if taken {
            Text("Another app already uses \(choice.label). Pick a different shortcut.")
                .font(.caption).foregroundStyle(.red)
        }
    }
}
