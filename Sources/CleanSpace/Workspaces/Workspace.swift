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
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CleanSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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

/// Activates a workspace: launches its apps, opens its links, optionally hides the rest.
/// Window positioning (needs Accessibility permission) is a planned follow-up.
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
            let keep = Set(workspace.apps)
            for app in ws.runningApplications where app.activationPolicy == .regular {
                guard let id = app.bundleIdentifier, !keep.contains(id),
                      id != Bundle.main.bundleIdentifier, id != "com.apple.finder" else { continue }
                app.hide()
            }
        }
    }
}
