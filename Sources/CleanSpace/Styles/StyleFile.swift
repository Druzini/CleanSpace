import AppKit
import UniformTypeIdentifiers

/// A style as one file (`.cleanstyle`): its look, widgets, Dock apps and photo.
/// Made to be handed to other people, so nothing personal goes in: no notes, tasks,
/// cities, calendars or blocked apps. What comes in is never trusted.
struct StyleFile: Codable, Equatable {
    static let fileExtension = "cleanstyle"
    static let currentVersion = 1
    static let maxBytes = 80_000_000

    static var type: UTType { UTType(exportedAs: "app.cleanspace.style", conformingTo: .data) }

    var version = currentVersion
    var style: Style
    var widgets: [WidgetInstance]
    /// The widgets were placed by CleanSpace, so another screen may place them again.
    var composed: Bool
    /// Bundle ids; the ones missing on the other Mac are skipped.
    var dock: [String]
    /// The photo's file, and its name (which carries the credit).
    var photo: Data?
    var photoName: String?

    enum Failure: LocalizedError, Equatable {
        case unreadable, tooNew, tooBig
        var errorDescription: String? {
            switch self {
            case .unreadable: "This isn't a CleanSpace style, or the file is damaged."
            case .tooNew: "This style was made with a newer version of CleanSpace."
            case .tooBig: "This style file is too big to open."
            }
        }
    }

    /// Widget settings about looks. Everything else may be personal and stays home.
    static let sharedSettings: Set<String> = ["greeting", "seconds", "face", "month", "days", "units", "variant", "tint", "hand",
                                              "fontSize", "plain", "band", "hideDone", "focus", "rest", "goal",
                                              "cpu", "memory", "disk", "network", "battery", "apps"]

    /// What leaves this Mac, and what's accepted from another one.
    var cleaned: StyleFile {
        var file = self
        file.style.customWallpaperPath = nil
        file.style.blockedApps = []
        file.style.isBuiltIn = false
        file.style.dim = min(max(file.style.dim.isFinite ? file.style.dim : 0, 0), 0.6)
        file.style.name = String(file.style.name.prefix(40))
        if file.style.name.trimmingCharacters(in: .whitespaces).isEmpty { file.style.name = "Style" }
        file.style.tagline = String(file.style.tagline.prefix(120))
        file.widgets = file.widgets.prefix(40).map { widget in
            var w = widget
            w.id = UUID()
            w.config = w.config.filter { Self.sharedSettings.contains($0.key) && $0.value.count <= 40 }
            w.size = WidgetSize(w: min(max(w.size.w, WidgetSize.minimum.w), 40), h: min(max(w.size.h, WidgetSize.minimum.h), 40))
            w.col = min(max(w.col, 0), 200); w.row = min(max(w.row, 0), 200)
            w.offsetX = min(max(w.offsetX, -200), 200); w.offsetY = min(max(w.offsetY, -200), 200)
            return w
        }
        file.dock = Array(file.dock.prefix(40))
        // A name only, never a path.
        file.photoName = file.photoName.map { String(($0 as NSString).lastPathComponent.suffix(120)) }
        return file
    }

    func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(cleaned)
    }

    static func decode(_ data: Data) throws -> StyleFile {
        struct Head: Decodable { var version: Int }
        guard data.count <= maxBytes else { throw Failure.tooBig }
        guard let head = try? PropertyListDecoder().decode(Head.self, from: data) else { throw Failure.unreadable }
        guard head.version <= currentVersion else { throw Failure.tooNew }
        guard let file = try? PropertyListDecoder().decode(StyleFile.self, from: data) else { throw Failure.unreadable }
        return file.cleaned
    }

    static func read(_ url: URL) throws -> StyleFile {
        // Checked before reading, so a huge file is never loaded.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw Failure.tooBig }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        return try decode(data)
    }
}

extension AppState {
    func styleFile(for id: String) -> StyleFile? {
        guard let style = styles.style(id) else { return nil }
        let library = PhotoLibrary.shared
        let path = style.customWallpaperPath
        let photo = path.flatMap { library.photo(atPath: $0) }
        // Library photos are named by their content; the shared name carries the credit instead.
        let name: String? = if let p = photo, let who = p.photographer, let uid = p.unsplashID {
            who.lowercased().replacingOccurrences(of: " ", with: "-") + "-\(uid)-unsplash." + (p.file as NSString).pathExtension
        } else {
            path.map { "photo." + ($0 as NSString).pathExtension }
        }
        return StyleFile(style: style, widgets: home.layout(for: id), composed: home.autoComposed.contains(id),
                         dock: dock.apps(for: id).compactMap { Bundle(path: $0)?.bundleIdentifier },
                         photo: path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }, photoName: name).cleaned
    }

    /// Adds the file as a new style and returns its id.
    func add(_ file: StyleFile) async -> String {
        var style = file.style
        style.id = "custom-" + UUID().uuidString.prefix(8).lowercased()
        if let data = file.photo {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("style-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent(file.photoName ?? "photo.jpg")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url)
            if let photo = await PhotoLibrary.shared.importFile(url) {
                style.customWallpaperPath = PhotoLibrary.shared.url(of: photo).path
            }
        }
        let apps = file.dock.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        if !apps.isEmpty { dock.install(apps, for: style.id) }
        home.install(file.widgets, for: style.id, composed: file.composed)
        let names = Set(styles.styles.map(\.name)), base = style.name
        var n = 2
        while names.contains(style.name) { style.name = "\(base) \(n)"; n += 1 }
        styles.styles.append(style)
        return style.id
    }

    // MARK: Panels

    func exportStyle(_ id: String) {
        guard let file = styleFile(for: id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [StyleFile.type]
        panel.nameFieldStringValue = file.style.name.replacingOccurrences(of: "/", with: "-")
        panel.message = "The file has the look, widgets, Dock apps and wallpaper. Notes, tasks and accounts stay here."
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try file.encoded().write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }

    func importStyle() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [StyleFile.type]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openStyleFile(url)
    }

    /// From the panel, or a double click in Finder. The current style changes only on a yes.
    func openStyleFile(_ url: URL) {
        Task { @MainActor in
            do {
                let id = await add(try StyleFile.read(url))
                let alert = NSAlert()
                alert.messageText = "“\(styles.style(id)?.name ?? "Style")” was added to your styles."
                alert.addButton(withTitle: "Use It Now")
                alert.addButton(withTitle: "Later")
                NSApp.activate()
                if alert.runModal() == .alertFirstButtonReturn { applyStyle(id) }
            } catch {
                NSApp.activate()
                NSAlert(error: error).runModal()
            }
        }
    }
}
