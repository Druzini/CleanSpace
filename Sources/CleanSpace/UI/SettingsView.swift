import SwiftUI

/// The Settings window, laid out like macOS System Settings: a searchable
/// sidebar with the account on top and colored icons, and a detail pane that
/// opens with the section's icon, name and a line about it.
enum SettingsPane: String, CaseIterable, Identifiable {
    case account, general, styles, dock, permissions, workspaces, cleanup, license, diagnostics, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Google Account"
        case .general: "General"
        case .styles: "Styles & Wallpaper"
        case .dock: "Dock & Desktop"
        case .permissions: "Permissions"
        case .workspaces: "Workspaces"
        case .cleanup: "Cleanup"
        case .license: "License"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle.fill"
        case .general: "gearshape.fill"
        case .styles: "paintpalette.fill"
        case .dock: "dock.rectangle"
        case .permissions: "hand.raised.fill"
        case .workspaces: "square.stack.3d.up.fill"
        case .cleanup: "wand.and.stars"
        case .license: "key.fill"
        case .diagnostics: "stethoscope"
        case .about: "info.circle.fill"
        }
    }

    /// System Settings' icon tile colors.
    var color: Color {
        switch self {
        case .account: Color(red: 0.26, green: 0.52, blue: 0.96)
        case .general: Color(white: 0.55)
        case .styles: Color(red: 0.69, green: 0.32, blue: 0.87)
        case .dock: Color(white: 0.2)
        case .permissions: Color(red: 0.2, green: 0.47, blue: 0.96)
        case .workspaces: Color(red: 0.2, green: 0.47, blue: 0.96)
        case .cleanup: Color(red: 0.98, green: 0.58, blue: 0.0)
        case .license: Color(red: 0.2, green: 0.73, blue: 0.35)
        case .diagnostics: Color(red: 0.95, green: 0.26, blue: 0.27)
        case .about: Color(white: 0.55)
        }
    }

    var blurb: String {
        switch self {
        case .account: "Sign in once for Gmail, Google Calendar, Tasks and Drive on your desktop."
        case .general: "The home screen, its widgets and the first-run setup."
        case .styles: "Each style is a whole desktop: its wallpaper, colors and where the widgets sit."
        case .dock: "Replace the macOS Dock and keep the desktop clean."
        case .permissions: "What macOS lets CleanSpace see, and why."
        case .workspaces: "Groups of apps, tabs and window layouts you open together."
        case .cleanup: "Tidy the Desktop and Downloads into place."
        case .license: "Your CleanSpace license."
        case .diagnostics: "Permissions, logs and a report for support."
        case .about: "Version and credits."
        }
    }

    /// Words a search can match besides the title.
    var keywords: String {
        switch self {
        case .account: "google gmail calendar tasks drive sign in oauth"
        case .general: "home screen widgets setup"
        case .styles: "style wallpaper theme color font look"
        case .dock: "dock desktop icons takeover finder"
        case .permissions: "permissions privacy calendar reminders location accessibility allow access"
        case .workspaces: "workspace apps tabs browser windows layout"
        case .cleanup: "clean downloads desktop files"
        case .license: "license key activate"
        case .diagnostics: "logs permissions report debug"
        case .about: "about version credits photos unsplash"
        }
    }
}

/// Which pane Settings shows; anything can send the user straight to one.
@MainActor
final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var pane: SettingsPane? = .general
    /// A style the Styles pane should open in its editor (consumed by the pane).
    @Published var styleID: String?

    /// Shows the Styles pane with `id` open in the editor.
    func openStyle(_ id: String) {
        pane = .styles
        styleID = id
    }
}

struct SettingsIcon: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [pane.color.opacity(0.85), pane.color], startPoint: .top, endPoint: .bottom)))
    }
}

struct SettingsView: View {
    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var account = GoogleAccount.shared
    @State private var query = ""

    private var panes: [SettingsPane] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = SettingsPane.allCases.filter { $0 != .account }
        guard !q.isEmpty else { return all }
        return all.filter { "\($0.title) \($0.keywords)".lowercased().contains(q) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $router.pane) {
                if query.isEmpty || SettingsPane.account.keywords.contains(query.lowercased()) {
                    accountRow.tag(SettingsPane.account)
                }
                Section {
                    ForEach(panes.filter { [.general, .styles, .dock, .permissions].contains($0) }) { row($0) }
                }
                Section {
                    ForEach(panes.filter { [.workspaces, .cleanup].contains($0) }) { row($0) }
                }
                Section {
                    ForEach(panes.filter { [.license, .diagnostics, .about].contains($0) }) { row($0) }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail(router.pane ?? .general)
                .navigationTitle((router.pane ?? .general).title)
        }
        .frame(minWidth: 760, idealWidth: 780, minHeight: 560, idealHeight: 620)
    }

    private func row(_ pane: SettingsPane) -> some View {
        Label { Text(pane.title) } icon: { SettingsIcon(pane: pane) }
            .tag(pane)
    }

    private var accountRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.6)], startPoint: .top, endPoint: .bottom))
                if case .signedIn(let email) = account.status {
                    Text(String(email.prefix(1)).uppercased()).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill").font(.system(size: 18)).foregroundStyle(.white)
                }
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                if case .signedIn(let email) = account.status {
                    Text(email).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Google Account").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("Sign in").font(.system(size: 13, weight: .semibold))
                    Text("with your Google Account").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func detail(_ pane: SettingsPane) -> some View {
        switch pane {
        case .account: AccountsSettings()
        case .general: GeneralSettings()
        case .styles: StylesSettings()
        case .dock: DockSettings()
        case .permissions: PermissionsSettings()
        case .workspaces: WorkspacesSettings()
        case .cleanup: CleanupSettings()
        case .license: LicenseSettings()
        case .diagnostics: DiagnosticsSettings()
        case .about: AboutSettings()
        }
    }
}

/// The top of a pane, as in System Settings: the big icon, the name, one line.
struct SettingsPaneHeader: View {
    let pane: SettingsPane

    var body: some View {
        Section {
            VStack(spacing: 8) {
                SettingsIcon(pane: pane, size: 56)
                Text(pane.title).font(.system(size: 17, weight: .bold))
                Text(pane.blurb).font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        Form {
            SettingsPaneHeader(pane: .general)
            Section("Home Screen") {
                Toggle("Show CleanSpace home screen", isOn: $settings.desktopLayerEnabled)
                Button("Edit Widgets…") { home.isEditing = true }
            }
            Section {
                Button("Run Setup Again…") { state.runSetup() }
            } footer: {
                Text("Suggests a desktop from how you use your Mac. It becomes a new style; yours stay as they are.")
            }
            Section("Go Back to macOS") {
                LabeledContent {
                    Button("Restore") { state.restoreMac() }
                } label: {
                    Text("Restore macOS")
                    Text("The macOS Dock, desktop and wallpaper return. CleanSpace waits in the menu bar.")
                }
                LabeledContent {
                    Button("Uninstall…") { Uninstaller.confirmAndRun(state) }
                } label: {
                    Text("Uninstall CleanSpace")
                    Text("Restores macOS and moves CleanSpace and its data to the Trash.")
                }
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
            SettingsPaneHeader(pane: .dock)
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
        NavigationStack {
            Form {
                SettingsPaneHeader(pane: .workspaces)
                Section {
                    if store.workspaces.isEmpty {
                        Text("No workspaces yet").foregroundStyle(.secondary)
                    }
                    ForEach(store.workspaces) { ws in
                        NavigationLink(value: ws.id) {
                            Label(ws.name, systemImage: ws.symbol)
                        }
                        .contextMenu {
                            Button("Delete", role: .destructive) { selection = ws.id; removeSelected() }
                        }
                    }
                } header: {
                    Text("Workspaces")
                } footer: {
                    HStack {
                        Spacer()
                        Button("Add Workspace") { addWorkspace() }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationDestination(for: Workspace.ID.self) { id in
                if let index = store.workspaces.firstIndex(where: { $0.id == id }) {
                    WorkspaceEditor(workspace: $store.workspaces[index])
                        .navigationTitle(store.workspaces[index].name)
                }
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
            SettingsPaneHeader(pane: .cleanup)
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
            SettingsPaneHeader(pane: .license)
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
