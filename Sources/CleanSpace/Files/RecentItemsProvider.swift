import AppKit

struct AppItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let icon: NSImage
    var id: URL { url }
}

/// Recently used apps (from running apps) and files (from Spotlight's last-used date).
@MainActor
final class RecentItemsProvider: ObservableObject {
    @Published private(set) var apps: [AppItem] = []
    @Published private(set) var files: [FileItem] = []

    private let query = NSMetadataQuery()
    private var observers: [NSObjectProtocol] = []

    func start() {
        refreshApps()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshApps() }
            })
        }

        let since = Date().addingTimeInterval(-14 * 24 * 3600) as NSDate
        query.predicate = NSPredicate(
            format: "kMDItemLastUsedDate >= %@ AND kMDItemContentTypeTree != 'com.apple.application' AND kMDItemContentTypeTree != 'public.folder'",
            since)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.readQuery() }
            })
        }
        query.start()
    }

    func stop() {
        query.stop()
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        observers.removeAll()
    }

    private func refreshApps() {
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in
                guard let url = app.bundleURL else { return nil }
                return AppItem(url: url, name: app.localizedName ?? url.lastPathComponent,
                               icon: app.icon ?? NSWorkspace.shared.icon(forFile: url.path))
            }
    }

    private func readQuery() {
        query.disableUpdates()
        defer { query.enableUpdates() }
        files = (0..<min(query.resultCount, 30)).compactMap { i in
            guard let item = query.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { return nil }
            let date = item.value(forAttribute: "kMDItemLastUsedDate") as? Date ?? .distantPast
            return FileItem(url: URL(fileURLWithPath: path), date: date)
        }
    }
}
