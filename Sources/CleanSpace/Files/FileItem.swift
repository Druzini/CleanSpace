import Foundation

struct FileItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var sourceLabel: String { url.deletingLastPathComponent().lastPathComponent }
}
