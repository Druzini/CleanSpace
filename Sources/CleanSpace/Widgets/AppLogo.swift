import SwiftUI
import AppKit

/// The official logo of the app a widget belongs to.
/// Mac apps give their own icon from the system; Google's web apps load their
/// product icon from Google's servers once and keep it in Application Support
/// (nothing is bundled in the app or the repo).
enum AppBrand: String, CaseIterable {
    case gmail, googleCalendar, googleTasks, googleDrive, googleKeep
    case appleCalendar, reminders, notes, weather, clock, music, activityMonitor, finder, games
    case spotify, youTubeMusic, youTube, soundCloud
    /// Our own widgets: drawn here, nothing to load.
    case cleanSpace

    /// Google product icons (gstatic "branding/product").
    var remoteURL: URL? {
        let name: String? = switch self {
        case .gmail: "gmail_2020q4"
        case .googleCalendar: "calendar_2020q4"
        case .googleTasks: "tasks"
        case .googleDrive: "drive_2020q4"
        case .googleKeep: "keep_2020q4"
        default: nil
        }
        if let name { return URL(string: "https://ssl.gstatic.com/images/branding/product/2x/\(name)_48dp.png")! }
        // Music services: their own site icon (the mark itself, not a Mac app tile).
        let site: String? = switch self {
        case .spotify: "open.spotify.com"
        case .youTubeMusic: "music.youtube.com"
        case .youTube: "www.youtube.com"
        case .soundCloud: "soundcloud.com"
        default: nil
        }
        return site.map { URL(string: "https://www.google.com/s2/favicons?domain=\($0)&sz=128")! }
    }

    var bundleID: String? {
        switch self {
        case .appleCalendar: "com.apple.iCal"
        case .reminders: "com.apple.reminders"
        case .notes: "com.apple.Notes"
        case .weather: "com.apple.weather"
        case .clock: "com.apple.clock"
        case .music: "com.apple.Music"
        case .activityMonitor: "com.apple.ActivityMonitor"
        case .finder: "com.apple.finder"
        case .games: "com.apple.games"
        default: nil
        }
    }

    /// Shown until (or if) the real logo can't be had.
    var fallbackSymbol: String {
        switch self {
        case .gmail: "envelope"
        case .googleCalendar, .appleCalendar: "calendar"
        case .googleTasks, .reminders: "checkmark.circle"
        case .googleDrive: "externaldrive"
        case .googleKeep, .notes: "note.text"
        case .weather: "cloud.sun"
        case .clock: "clock"
        case .music, .spotify, .youTubeMusic, .soundCloud: "music.note"
        case .youTube: "play.rectangle.fill"
        case .cleanSpace: "sparkles"
        case .activityMonitor: "gauge.with.dots.needle.33percent"
        case .finder: "folder"
        case .games: "gamecontroller"
        }
    }
}

@MainActor
final class AppLogoStore: ObservableObject {
    static let shared = AppLogoStore()
    @Published private(set) var images: [AppBrand: NSImage] = [:]
    private var loading: Set<AppBrand> = []

    private var folder: URL {
        AppEnvironment.dataDirectory().appendingPathComponent("logos", isDirectory: true)
    }

    func image(_ brand: AppBrand) -> NSImage? {
        if let img = images[brand] { return img }
        load(brand)
        return nil
    }

    private func load(_ brand: AppBrand) {
        guard !loading.contains(brand) else { return }
        loading.insert(brand)
        if let id = brand.bundleID {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                images[brand] = NSWorkspace.shared.icon(forFile: url.path)
            }
            return
        }
        guard let remote = brand.remoteURL else { return }
        let file = folder.appendingPathComponent(brand.rawValue + ".png")
        if let img = NSImage(contentsOf: file) { images[brand] = img; return }
        Task {
            guard let (data, response) = try? await URLSession.shared.data(from: remote),
                  (response as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data) else {
                loading.remove(brand)  // try again next time it's shown
                return
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file)
            images[brand] = img
        }
    }
}

struct AppLogo: View {
    let brand: AppBrand
    var size: CGFloat = 20
    @ObservedObject private var store = AppLogoStore.shared
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Group {
            if brand == .cleanSpace {
                CleanSpaceMark()
            } else if let img = store.image(brand) {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: brand.fallbackSymbol).font(.system(size: size * 0.8))
                    .foregroundStyle(theme.m3.onSurface)
            }
        }
        .frame(width: size, height: size)
        // Mac app icons carry transparent margins; scale them to match Google's tight marks.
        .scaleEffect(brand.bundleID != nil ? 1.25 : 1)
        .accessibilityLabel(Text(brand.rawValue))
    }
}
