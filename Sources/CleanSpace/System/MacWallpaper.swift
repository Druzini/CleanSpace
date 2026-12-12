import AppKit

/// The Mac's own wallpaper, behind CleanSpace's home screen. It's hidden, but macOS
/// draws the menu bar over it, so it has to be the style's photo too.
@MainActor
enum MacWallpaper {
    /// Where macOS keeps the wallpaper of every display and Space. Saved and put back
    /// whole, because an Aerial video or a shuffle can't be read through the public API.
    nonisolated static let store = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    nonisolated static func snapshot(of store: URL = store) -> Data? { try? Data(contentsOf: store) }

    /// Writes the saved wallpaper settings back. False when there's nothing to write or it failed.
    nonisolated static func putBack(_ saved: Data?, to store: URL = store) -> Bool {
        guard let saved, !saved.isEmpty else { return false }
        return (try? saved.write(to: store, options: .atomic)) != nil
    }

    /// Shows the photo on every display, on the Space in front.
    static func show(_ path: String) {
        let url = URL(fileURLWithPath: path)
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true,
        ]
        for screen in NSScreen.screens where NSWorkspace.shared.desktopImageURL(for: screen) != url {
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            } catch {
                Log.takeover.error("mac wallpaper: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
