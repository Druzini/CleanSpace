import SwiftUI
import AppKit

struct Workspace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var symbol: String = "briefcase"
    var color: WorkspaceColor = .blue
    /// Bundle identifiers of apps to launch.
    var apps: [String] = []
    /// Files, folders or web links to open.
    var links: [URL] = []
    /// Hide apps that aren't part of this workspace.
    var hideOthers = true
    /// Saved window positions, restored on activation (needs Accessibility access).
    var windows: [WindowSnapshot] = []
    /// Saved browser windows and their tabs, reopened on activation.
    var tabs: [BrowserWindowTabs] = []
}

extension Workspace {
    /// Tolerant decoding so workspaces saved by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "briefcase"
        color = try c.decodeIfPresent(WorkspaceColor.self, forKey: .color) ?? .blue
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        links = try c.decodeIfPresent([URL].self, forKey: .links) ?? []
        hideOthers = try c.decodeIfPresent(Bool.self, forKey: .hideOthers) ?? true
        windows = try c.decodeIfPresent([WindowSnapshot].self, forKey: .windows) ?? []
        tabs = try c.decodeIfPresent([BrowserWindowTabs].self, forKey: .tabs) ?? []
    }
}

enum WorkspaceColor: String, Codable, CaseIterable {
    case blue, purple, pink, orange, green, teal, gray
    var swiftUI: Color {
        switch self {
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .teal: .teal
        case .gray: .gray
        }
    }
}

/// Persists workspaces as JSON in Application Support.
@MainActor
final class WorkspaceStore: ObservableObject {
    @Published var workspaces: [Workspace] = [] { didSet { save() } }

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let dir = AppEnvironment.dataDirectory()
        self.fileURL = fileURL ?? dir.appendingPathComponent("workspaces.json")
        if let data = try? Data(contentsOf: self.fileURL),
           let decoded = try? JSONDecoder().decode([Workspace].self, from: data) {
            workspaces = decoded
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(workspaces) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// Activates a workspace: launches its apps, opens its links, optionally hides
/// the rest, then moves windows back to their saved layout.
@MainActor
enum WorkspaceLauncher {
    static func activate(_ workspace: Workspace) {
        let ws = NSWorkspace.shared
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        for bundleID in workspace.apps {
            if let url = ws.urlForApplication(withBundleIdentifier: bundleID) {
                ws.openApplication(at: url, configuration: config)
            }
        }
        workspace.links.forEach { ws.open($0) }

        if workspace.hideOthers {
            let keep = Set(workspace.apps + workspace.tabs.map(\.browser))
            for app in ws.runningApplications where app.activationPolicy == .regular {
                guard let id = app.bundleIdentifier, !keep.contains(id),
                      id != Bundle.main.bundleIdentifier, id != "com.apple.finder" else { continue }
                app.hide()
            }
        }

        let tabs = workspace.tabs, windows = workspace.windows
        if !tabs.isEmpty || !windows.isEmpty {
            Task {
                // Tabs first, so their windows exist when the layout is put back.
                if !tabs.isEmpty { await BrowserTabs.restoreAsync(tabs) }
                if !windows.isEmpty { await WindowManager.restore(windows) }
            }
        }
    }

    /// Saves the current windows of the workspace's apps into the store.
    static func captureLayout(of workspaceID: Workspace.ID, in store: WorkspaceStore) {
        guard WindowManager.isTrusted else { WindowManager.requestAccess(); return }
        guard let i = store.workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        store.workspaces[i].windows = WindowManager.capture(bundleIDs: store.workspaces[i].apps)
    }
}
