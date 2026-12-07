import Foundation

/// Watches Desktop and Downloads and lists files that arrived recently.
@MainActor
final class InboxMonitor: ObservableObject {
    @Published private(set) var items: [FileItem] = []

    /// How far back counts as "new".
    var window: TimeInterval = 7 * 24 * 3600

    private var folders: [URL] = []
    private var sources: [DispatchSourceFileSystemObject] = []

    func start(folders: [URL]) {
        stop()
        self.folders = folders
        for folder in folders {
            let fd = open(folder.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.refresh() }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
        refresh()
    }

    func stop() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
    }

    func refresh() {
        let cutoff = Date().addingTimeInterval(-window)
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey]
        var found: [FileItem] = []
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            for url in urls {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let date = values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
                if date >= cutoff { found.append(FileItem(url: url, date: date)) }
            }
        }
        items = found.sorted { $0.date > $1.date }
    }
}
