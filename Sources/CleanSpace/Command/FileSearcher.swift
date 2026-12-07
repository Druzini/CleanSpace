import Foundation

/// Finds files by name with Spotlight (NSMetadataQuery), most recently used
/// first. Searches the home folder only and skips apps, Library and hidden files.
@MainActor
final class FileSearcher {
    var onResults: ([String]) -> Void = { _ in }
    static let limit = 6

    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private var debounce: Task<Void, Never>?

    func search(_ text: String) {
        debounce?.cancel()
        stop()
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { onResults([]); return }
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.start(text)
        }
    }

    func stop() {
        query?.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        query = nil
        observer = nil
    }

    private func start(_ text: String) {
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemDisplayName LIKE[cd] %@ AND kMDItemContentType != %@",
                                  "*\(text)*", "com.apple.application-bundle")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(q) }
        }
        query = q
        q.start()
    }

    private func finish(_ q: NSMetadataQuery) {
        q.disableUpdates()
        var paths: [String] = []
        for i in 0..<q.resultCount where paths.count < Self.limit {
            guard let item = q.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  Self.isUseful(path) else { continue }
            paths.append(path)
        }
        stop()
        onResults(paths)
    }

    /// Leaves out the noise Spotlight finds in a home folder.
    nonisolated static func isUseful(_ path: String) -> Bool {
        !path.contains("/Library/") && !path.contains("/.") && !path.contains("/node_modules/")
            && !path.hasSuffix(".app") && !path.contains(".app/")
    }
}
