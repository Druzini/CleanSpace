import Foundation

/// Files Desktop items into ~/Documents/CleanSpace/<Category>/ by rule, with undo.
@MainActor
final class DesktopCleaner: ObservableObject {
    struct Move: Hashable { let from: URL; let to: URL }
    struct Result { let moves: [Move]; let failures: [URL] }

    @Published var rules: [CleanupRule] { didSet { saveRules() } }
    @Published private(set) var lastResult: Result?

    let source: URL
    let destinationRoot: URL
    private let fm = FileManager.default
    private let rulesKey = "cleanupRules"

    init(source: URL? = nil, destinationRoot: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.source = source ?? home.appendingPathComponent("Desktop")
        self.destinationRoot = destinationRoot ?? home.appendingPathComponent("Documents/CleanSpace")
        if let data = AppEnvironment.defaults.data(forKey: rulesKey),
           let saved = try? JSONDecoder().decode([CleanupRule].self, from: data) {
            rules = saved
        } else {
            rules = CleanupRule.defaults
        }
    }

    func destinationFolder(for url: URL) -> String {
        rules.first { $0.matches(url) }?.folder ?? CleanupRule.fallbackFolder
    }

    @discardableResult
    func cleanDesktop() -> Result {
        let items = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        var moves: [Move] = []
        var failures: [URL] = []
        for url in items {
            // Leave folders and aliases to the user; only file loose items.
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir && url.pathExtension.isEmpty { continue }

            let folder = destinationRoot.appendingPathComponent(destinationFolder(for: url))
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = uniqueURL(for: url.lastPathComponent, in: folder)
                try fm.moveItem(at: url, to: target)
                moves.append(Move(from: url, to: target))
            } catch {
                failures.append(url)
            }
        }
        let result = Result(moves: moves, failures: failures)
        lastResult = moves.isEmpty ? nil : result
        return result
    }

    func undoLast() {
        guard let lastResult else { return }
        for move in lastResult.moves.reversed() where !fm.fileExists(atPath: move.from.path) {
            try? fm.moveItem(at: move.to, to: move.from)
        }
        self.lastResult = nil
    }

    func resetRules() { rules = CleanupRule.defaults }

    private func uniqueURL(for name: String, in folder: URL) -> URL {
        var candidate = folder.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            AppEnvironment.defaults.set(data, forKey: rulesKey)
        }
    }
}
