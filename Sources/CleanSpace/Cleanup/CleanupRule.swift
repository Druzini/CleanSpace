import Foundation

/// Maps file extensions to a destination folder name.
struct CleanupRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var folder: String
    var extensions: Set<String>
    /// Optional filename prefix match (e.g. "Screenshot").
    var namePrefix: String? = nil

    func matches(_ url: URL) -> Bool {
        if let namePrefix, url.lastPathComponent.hasPrefix(namePrefix) { return true }
        return extensions.contains(url.pathExtension.lowercased())
    }

    /// Ordered: first match wins, so specific rules come first.
    static let defaults: [CleanupRule] = [
        CleanupRule(folder: "Screenshots", extensions: [], namePrefix: "Screenshot"),
        CleanupRule(folder: "Images", extensions: ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "svg"]),
        CleanupRule(folder: "Documents", extensions: ["pdf", "doc", "docx", "pages", "txt", "rtf", "md", "key", "ppt", "pptx"]),
        CleanupRule(folder: "Spreadsheets", extensions: ["xls", "xlsx", "numbers", "csv"]),
        CleanupRule(folder: "Media", extensions: ["mp4", "mov", "m4v", "mp3", "m4a", "wav", "aiff"]),
        CleanupRule(folder: "Archives", extensions: ["zip", "rar", "7z", "tar", "gz", "dmg", "pkg"]),
        CleanupRule(folder: "Code", extensions: ["swift", "js", "ts", "py", "json", "html", "css", "sh"]),
    ]

    static let fallbackFolder = "Other"
}
