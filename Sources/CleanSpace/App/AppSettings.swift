import Foundation

/// App-wide preferences, persisted in UserDefaults.
/// Look and layout live in each Style (see StyleStore).
@MainActor
final class AppSettings: ObservableObject {
    private let defaults = AppEnvironment.defaults

    var onDesktopLayerToggle: ((Bool) -> Void)?

    @Published var desktopLayerEnabled: Bool {
        didSet {
            defaults.set(desktopLayerEnabled, forKey: Keys.desktopLayer)
            onDesktopLayerToggle?(desktopLayerEnabled)
        }
    }

    @Published var setupCompleted: Bool {
        didSet { defaults.set(setupCompleted, forKey: Keys.setup) }
    }

    /// Folders watched by the Inbox tray.
    var inboxFolders: [URL] {
        let fm = FileManager.default
        return [fm.urls(for: .desktopDirectory, in: .userDomainMask).first,
                fm.urls(for: .downloadsDirectory, in: .userDomainMask).first].compactMap { $0 }
    }

    init() {
        defaults.register(defaults: [Keys.desktopLayer: true])
        desktopLayerEnabled = defaults.bool(forKey: Keys.desktopLayer)
        setupCompleted = defaults.bool(forKey: Keys.setup)
    }

    private enum Keys {
        static let desktopLayer = "desktopLayerEnabled"
        static let setup = "setupCompleted"
    }
}
