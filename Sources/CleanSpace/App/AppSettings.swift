import Foundation

/// User preferences, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    var onDesktopLayerToggle: ((Bool) -> Void)?

    @Published var desktopLayerEnabled: Bool {
        didSet {
            defaults.set(desktopLayerEnabled, forKey: Keys.desktopLayer)
            onDesktopLayerToggle?(desktopLayerEnabled)
        }
    }

    @Published var dimWallpaper: Double {
        didSet { defaults.set(dimWallpaper, forKey: Keys.dim) }
    }

    @Published var showClock: Bool {
        didSet { defaults.set(showClock, forKey: Keys.clock) }
    }

    /// Folders watched by the Inbox tray.
    var inboxFolders: [URL] {
        let fm = FileManager.default
        return [fm.urls(for: .desktopDirectory, in: .userDomainMask).first,
                fm.urls(for: .downloadsDirectory, in: .userDomainMask).first].compactMap { $0 }
    }

    init() {
        defaults.register(defaults: [Keys.desktopLayer: true, Keys.dim: 0.15, Keys.clock: true])
        desktopLayerEnabled = defaults.bool(forKey: Keys.desktopLayer)
        dimWallpaper = defaults.double(forKey: Keys.dim)
        showClock = defaults.bool(forKey: Keys.clock)
    }

    private enum Keys {
        static let desktopLayer = "desktopLayerEnabled"
        static let dim = "dimWallpaper"
        static let clock = "showClock"
    }
}
