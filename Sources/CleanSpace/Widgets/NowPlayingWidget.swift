import SwiftUI
import AppKit
import CoreImage

// MARK: - Model (pure, unit-tested)

/// Where a track is playing: a music app, or a web player in a browser tab.
enum MediaSource: Hashable {
    case spotify, music
    case web(WebService, browser: String)

    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Music"
        case .web(let service, _): service.name
        }
    }

    /// "Spotify", or "Spotify · Chrome" for a web player.
    var label: String {
        if case .web(let service, let browser) = self { return "\(service.name) · \(browser)" }
        return name
    }

    var color: Color {
        switch self {
        case .spotify: Color(hex: "#1DB954")!
        case .music: Color(hex: "#FA2D48")!
        case .web(let service, _): service.color
        }
    }

    var isWeb: Bool { if case .web = self { true } else { false } }
    var isYouTube: Bool { if case .web(.youTube, _) = self { true } else { false } }
}

enum WebService: String, CaseIterable {
    case spotify, youTubeMusic, youTube, soundCloud

    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .youTubeMusic: "YouTube Music"
        case .youTube: "YouTube"
        case .soundCloud: "SoundCloud"
        }
    }

    var color: Color {
        switch self {
        case .spotify: Color(hex: "#1DB954")!
        case .youTubeMusic, .youTube: Color(hex: "#FF0033")!
        case .soundCloud: Color(hex: "#FF5500")!
        }
    }
}

struct MediaTrack: Equatable {
    var source: MediaSource
    var title: String
    var artist: String
    var album = ""
    var artworkURL: URL?
    /// nil when the source can't say (most web players).
    var isPlaying: Bool?
    var position: Double = 0
    var duration: Double = 0
    var readAt = Date()

    /// One key per song, for artwork and colors.
    var key: String { "\(source.name)|\(title)|\(artist)" }

    /// Where playback is now, moving on between readings while it plays.
    func position(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let moved = isPlaying == true ? date.timeIntervalSince(readAt) : 0
        return min(max(position + moved, 0), duration)
    }

    static func == (a: MediaTrack, b: MediaTrack) -> Bool {
        a.source == b.source && a.title == b.title && a.artist == b.artist && a.isPlaying == b.isPlaying
            && abs(a.position - b.position) < 1.5 && a.duration == b.duration && a.artworkURL == b.artworkURL
    }
}

enum WebMedia {
    /// Reads what a browser tab is playing from its address and title.
    ///   Spotify:    "Song • Artist" while playing, "Spotify – Web Player…" otherwise
    ///   SoundCloud: "▶ Song by Artist" while playing
    ///   YouTube:    "(3) Video – YouTube"
    static func parse(url: String, title raw: String, browser: String) -> MediaTrack? {
        guard let host = URL(string: url)?.host?.lowercased() else { return nil }
        let title = raw.trimmingCharacters(in: .whitespaces)
        if host.hasSuffix("open.spotify.com") {
            let parts = title.components(separatedBy: " • ")
            // Paused, the tab shows the site's own title: keep it, so Play is one click away.
            guard parts.count >= 2, !parts[0].isEmpty else {
                return MediaTrack(source: .web(.spotify, browser: browser), title: "", artist: "", isPlaying: false)
            }
            return MediaTrack(source: .web(.spotify, browser: browser), title: parts[0],
                              artist: parts[1...].joined(separator: ", "), isPlaying: true)
        }
        if host.hasSuffix("music.youtube.com") {
            let name = strip(title, suffixes: [" - YouTube Music"])
            guard !name.isEmpty, name != "YouTube Music" else { return nil }
            let (song, artist) = split(name, by: " - ")
            return MediaTrack(source: .web(.youTubeMusic, browser: browser), title: song, artist: artist)
        }
        if host.hasSuffix("youtube.com"), url.contains("/watch") {
            var name = strip(title, suffixes: [" - YouTube"])
            if name.hasPrefix("("), let close = name.firstIndex(of: ")") {
                name = String(name[name.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }
            guard !name.isEmpty else { return nil }
            return MediaTrack(source: .web(.youTube, browser: browser), title: name, artist: "")
        }
        if host.hasSuffix("soundcloud.com") {
            let playing = title.hasPrefix("▶")
            guard playing else { return nil }
            let name = strip(String(title.dropFirst()).trimmingCharacters(in: .whitespaces), suffixes: [" | Listen online for free on SoundCloud"])
            let (song, artist) = split(name, by: " by ")
            return MediaTrack(source: .web(.soundCloud, browser: browser), title: song, artist: artist, isPlaying: true)
        }
        return nil
    }

    private static func strip(_ s: String, suffixes: [String]) -> String {
        var out = s
        for suffix in suffixes where out.hasSuffix(suffix) { out = String(out.dropLast(suffix.count)) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func split(_ s: String, by separator: String) -> (String, String) {
        guard let range = s.range(of: separator) else { return (s, "") }
        return (String(s[..<range.lowerBound]), String(s[range.upperBound...]))
    }
}

enum MediaPicker {
    /// What to show when several things could be playing: something that is
    /// playing beats something paused; a music app beats a web tab; a web player
    /// that says it's playing beats one that can't say.
    static func pick(_ tracks: [MediaTrack]) -> MediaTrack? {
        func rank(_ t: MediaTrack) -> Int {
            guard let playing = t.isPlaying else { return 3 }
            return playing ? (t.source.isWeb ? 1 : 0) : (t.source.isWeb ? 4 : 2)
        }
        return tracks.enumerated().min { a, b in
            (rank(a.element), a.offset) < (rank(b.element), b.offset)
        }?.element
    }
}

// MARK: - Reader

/// Reads and controls players. AppleScript runs on its own queue, so a busy or
/// hung player never freezes the desktop. It never launches anything: every
/// script first checks the app is running.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    @Published private(set) var track: MediaTrack?
    /// A music app that refused Automation access.
    @Published private(set) var needsPermission: String?

    private var viewers = 0
    private var timer: Timer?
    private var busy = false
    private let queue = DispatchQueue(label: "app.cleanspace.nowplaying")

    static let browsers: [(id: String, name: String, safari: Bool)] = [
        ("com.google.Chrome", "Chrome", false),
        ("com.apple.Safari", "Safari", true),
        ("com.microsoft.edgemac", "Edge", false),
        ("com.brave.Browser", "Brave", false),
        ("company.thebrowser.Browser", "Arc", false),
    ]

    func attach() {
        viewers += 1
        Log.media.notice("now playing: widget on screen (\(self.viewers, privacy: .public))")
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func detach() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let browsers = Self.browsers.filter { running.contains($0.id) }
        let spotify = running.contains("com.spotify.client"), music = running.contains("com.apple.Music")
        queue.async {
            var found: [MediaTrack] = []
            var denied: String?
            if spotify {
                switch PlayerScript.readApp(.spotify) {
                case .track(let t): found.append(t)
                case .denied: denied = "Spotify"
                case .none: break
                }
            }
            if music {
                switch PlayerScript.readApp(.music) {
                case .track(let t): found.append(t)
                case .denied: denied = denied ?? "Music"
                case .none: break
                }
            }
            // Browser tabs only when no app is playing: each browser asks for access once.
            if !found.contains(where: { $0.isPlaying == true }) {
                for browser in browsers { found += PlayerScript.readTabs(browser) }
            }
            let picked = MediaPicker.pick(found)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = false
                    if picked?.key != self.track?.key || picked?.isPlaying != self.track?.isPlaying {
                        // Where it came from is logged; the song itself stays private.
                        Log.media.notice("now playing: \(picked?.source.label ?? "nothing", privacy: .public) playing=\(String(describing: picked?.isPlaying), privacy: .public) title=\(picked?.title ?? "", privacy: .private) [checked \(browsers.count, privacy: .public) browsers, denied=\(denied ?? "-", privacy: .public)]")
                    }
                    if picked != self.track { self.track = picked }
                    self.needsPermission = picked == nil ? denied : nil
                    if let picked { ArtworkStore.shared.load(for: picked) }
                }
            }
        }
    }

    func playPause() { control(app: "playpause", key: MediaKey.play) }
    func next() { control(app: "next track", key: MediaKey.next) }
    func previous() { control(app: "previous track", key: MediaKey.previous) }

    func seek(to seconds: Double) {
        guard let track, !track.source.isWeb else { return }
        let id = track.source == .spotify ? "com.spotify.client" : "com.apple.Music"
        queue.async { PlayerScript.run("tell application id \"\(id)\" to set player position to \(Int(seconds))") }
        self.track?.position = seconds
        self.track?.readAt = Date()
    }

    /// Open the app (or bring the browser forward) that's playing.
    func reveal() {
        let id: String?
        switch track?.source {
        case .spotify: id = "com.spotify.client"
        case .music: id = "com.apple.Music"
        case .web(_, let browser): id = Self.browsers.first { $0.name == browser }?.id
        case nil: id = nil
        }
        if let id, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func control(app verb: String, key: Int32) {
        guard let track else { return }
        switch track.source {
        case .spotify, .music:
            let id = track.source == .spotify ? "com.spotify.client" : "com.apple.Music"
            queue.async { PlayerScript.run("tell application id \"\(id)\" to \(verb)") }
            if verb == "playpause" { self.track?.isPlaying = !(track.isPlaying ?? false); self.track?.readAt = Date() }
        case .web:
            // Browsers take the keyboard's media keys for their web players.
            MediaKey.press(key)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }
}

enum MediaKey {
    static let play: Int32 = 16, next: Int32 = 17, previous: Int32 = 18

    /// Sends a media key press as if from the keyboard.
    static func press(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// The AppleScript side. Only ever called on NowPlaying's queue.
enum PlayerScript {
    enum Result { case track(MediaTrack), denied, none }

    static func readApp(_ source: MediaSource) -> Result {
        let spotify = source == .spotify
        let id = spotify ? "com.spotify.client" : "com.apple.Music"
        let artwork = spotify ? "(artwork url of t)" : "\"\""
        let duration = spotify ? "((duration of t) / 1000)" : "(duration of t)"
        let album = "(album of t)"
        let script = """
        if application id "\(id)" is not running then return ""
        tell application id "\(id)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & \(album) & linefeed & \(artwork) & linefeed & (player state as string) & linefeed & (player position as string) & linefeed & (\(duration) as string)
        end tell
        """
        let (output, code) = execute(script)
        if code == -1743 { return .denied }
        guard let output, !output.isEmpty else { return .none }
        let p = output.components(separatedBy: "\n")
        guard p.count >= 7 else { return .none }
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return .track(MediaTrack(source: source, title: p[0], artist: p[1], album: p[2],
                                 artworkURL: p[3].isEmpty ? nil : URL(string: p[3]),
                                 isPlaying: p[4] == "playing", position: number(p[5]), duration: number(p[6])))
    }

    /// Every tab's address and title in one round trip.
    static func readTabs(_ browser: (id: String, name: String, safari: Bool)) -> [MediaTrack] {
        let title = browser.safari ? "name" : "title"
        let script = """
        if application id "\(browser.id)" is not running then return ""
        set out to ""
        -- Inside the browser's tell block "tab" means a browser tab, so name the separator first.
        set sep to character id 9
        tell application id "\(browser.id)"
            repeat with w in windows
                repeat with t in tabs of w
                    set out to out & (URL of t) & sep & (\(title) of t) & linefeed
                end repeat
            end repeat
        end tell
        return out
        """
        let (result, code) = execute(script)
        guard let output = result else {
            Log.media.notice("tabs: \(browser.name, privacy: .public) gave nothing (error \(code ?? 0, privacy: .public))")
            return []
        }
        let lines = output.split(separator: "\n")
        return lines.compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return WebMedia.parse(url: parts[0], title: parts[1], browser: browser.name)
        }
    }

    /// Music keeps artwork inside the file, not at a URL.
    static func musicArtwork() -> NSImage? {
        let script = """
        if application id "com.apple.Music" is not running then return ""
        tell application id "com.apple.Music" to return raw data of artwork 1 of current track
        """
        var error: NSDictionary?
        guard let result = NSAppleScript(source: script)?.executeAndReturnError(&error), error == nil else { return nil }
        return NSImage(data: result.data)
    }

    @discardableResult
    static func run(_ source: String) -> String? { execute(source).0 }

    static func execute(_ source: String) -> (String?, Int?) {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let code = error?[NSAppleScript.errorNumber] as? Int { return (nil, code) }
        return (result?.stringValue, nil)
    }
}

// MARK: - Artwork

/// Album art and its main color, one fetch per song.
@MainActor
final class ArtworkStore: ObservableObject {
    static let shared = ArtworkStore()

    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var colors: [String: Color] = [:]
    private var pending: Set<String> = []
    /// Look up covers on Apple's public iTunes Search when the player gives none.
    var onlineLookup: Bool { AppEnvironment.defaults.object(forKey: "nowPlaying.lookup") as? Bool ?? true }

    func load(for track: MediaTrack) {
        let key = track.key
        guard images[key] == nil, !pending.contains(key), !track.source.isYouTube else { return }
        pending.insert(key)
        let lookup = onlineLookup
        Task.detached(priority: .utility) {
            var image: NSImage?
            if let url = track.artworkURL {
                image = await Self.download(url)
            } else if track.source == .music {
                image = await withCheckedContinuation { c in
                    DispatchQueue(label: "app.cleanspace.artwork").async { c.resume(returning: PlayerScript.musicArtwork()) }
                }
            }
            if image == nil, lookup, !track.artist.isEmpty, case .web(let service, _) = track.source, service != .youTube {
                image = await Self.lookup(title: track.title, artist: track.artist)
            }
            let found = image
            let color = found.flatMap(Self.averageColor)
            await MainActor.run {
                self.pending.remove(key)
                if let found { self.images[key] = found }
                if let color { self.colors[key] = color }
                // Keep the cache small.
                if self.images.count > 40 { self.images.removeAll(); self.colors.removeAll() }
            }
        }
    }

    nonisolated private static func download(_ url: URL) async -> NSImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }

    nonisolated private static func lookup(title: String, artist: String) async -> NSImage? {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [.init(name: "term", value: "\(artist) \(title)"), .init(name: "entity", value: "song"),
                            .init(name: "limit", value: "1")]
        guard let url = parts.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let small = first["artworkUrl100"] as? String,
              let big = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")) else { return nil }
        return await download(big)
    }

    nonisolated private static func averageColor(_ image: NSImage) -> Color? {
        guard let tiff = image.tiffRepresentation, let input = CIImage(data: tiff),
              let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()])
            .render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                    format: .RGBA8, colorSpace: nil)
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}

// MARK: - Views

struct NowPlayingWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var player = NowPlaying.shared
    @ObservedObject private var art = ArtworkStore.shared
    @Environment(\.nativeLook) private var native

    var body: some View {
        Group {
            if native, let track = player.track {
                MediaNative(track: track, size: widget.size.design, artwork: art.images[track.key], color: art.colors[track.key],
                            playPause: player.playPause, next: player.next, previous: player.previous, reveal: player.reveal)
            } else if native, player.needsPermission == nil {
                MediaNativeIdle(size: widget.size.design)
            } else if let track = player.track {
                NowPlayingContent(track: track, size: widget.size.design, artwork: art.images[track.key],
                                  color: art.colors[track.key],
                                  playPause: player.playPause, next: player.next, previous: player.previous,
                                  seek: player.seek, reveal: player.reveal)
            } else if let app = player.needsPermission {
                M3EmptyState(symbol: "lock.fill", title: "Allow CleanSpace to control \(app)",
                             actionTitle: "Open Settings", action: {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }, compact: widget.size.design == .small.design)
            } else {
                NowPlayingIdle(size: widget.size.design)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { player.attach() }
        .onDisappear { player.detach() }
    }
}

/// Nothing playing: a quiet record and a way to start music.
struct NowPlayingIdle: View {
    let size: WidgetSize
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let big = size.h >= 4
        VStack(spacing: 10) {
            ZStack {
                ExpressiveShape(kind: .cookie9).fill(theme.m3.primaryContainer)
                ExpressiveShape(kind: .cookie9).stroke(theme.m3.onPrimaryContainer.opacity(0.12), lineWidth: 5).padding(10)
                Image(systemName: "music.note").font(.system(size: big ? 30 : 20, weight: .bold))
                    .foregroundStyle(theme.m3.onPrimaryContainer)
            }
            .frame(width: big ? 96 : 58, height: big ? 96 : 58)
            .neonGlow(theme.m3.primary, radius: 8)
            Text("Nothing playing").font(theme.type.title(14)).foregroundStyle(theme.m3.onSurface)
            if big {
                Text("Plays from Spotify and Music, or Spotify, YouTube and SoundCloud in your browser.")
                    .font(theme.type.body(11)).foregroundStyle(theme.m3.onSurfaceVariant).multilineTextAlignment(.center)
                    .frame(maxWidth: 230)
            }
            if size != .small.design, let player = Self.installedPlayer {
                M3Button(title: "Open \(player.name)", symbol: "play.fill", filled: true) {
                    NSWorkspace.shared.openApplication(at: player.url, configuration: .init())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Spotify if installed, otherwise Music.
    static var installedPlayer: (name: String, url: URL)? {
        let ws = NSWorkspace.shared
        if let url = ws.urlForApplication(withBundleIdentifier: "com.spotify.client") { return ("Spotify", url) }
        if let url = ws.urlForApplication(withBundleIdentifier: "com.apple.Music") { return ("Music", url) }
        return nil
    }
}

struct NowPlayingContent: View {
    let track: MediaTrack
    let size: WidgetSize
    var artwork: NSImage?
    var color: Color?
    var playPause: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var seek: (Double) -> Void = { _ in }
    var reveal: () -> Void = {}
    @Environment(\.widgetTheme) private var theme

    private var isSmall: Bool { size.w < 4 && size.h < 4 }
    private var isLarge: Bool { size.h >= 4 }
    private var tint: Color { color ?? track.source.color }
    /// Material colors from the cover, like Android's media player.
    private var art: MaterialScheme { MaterialScheme(seed: tint, dark: true) }
    private var playing: Bool { track.isPlaying != false }

    var body: some View {
        Group {
            if isSmall { small } else if isLarge { large } else { medium }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackdrop(backdrop)
    }

    private var backdrop: WidgetBackdrop {
        if let artwork { return .picture("art-" + track.key, artwork, tint: tint) }
        let c = track.source.color
        return .gradient("np-" + track.source.name, [c.mixed(with: .black, by: 0.35), c.mixed(with: .black, by: 0.7)])
    }

    // 2×2: cover, title, and one big play button.
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                cover(58)
                Spacer(minLength: 0)
                sourceBadge
            }
            Spacer(minLength: 4)
            titles(compact: true)
            HStack(alignment: .center) {
                progressLine.frame(maxWidth: .infinity)
                playButton(30)
            }
            .padding(.top, 4)
        }
    }

    // 4×2: cover on the left, everything else on the right.
    private var medium: some View {
        HStack(spacing: 14) {
            cover(nil).aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 4) {
                sourceBadge
                Spacer(minLength: 0)
                titles(compact: false)
                progress
                controls(big: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // 4×4: a big cover, then the song and the controls.
    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                cover(nil).aspectRatio(1, contentMode: .fit).frame(maxHeight: 150)
                VStack(alignment: .leading, spacing: 6) {
                    sourceBadge
                    Spacer(minLength: 0)
                    titles(compact: false)
                    if !track.album.isEmpty {
                        Text(track.album).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            progress
            controls(big: true)
        }
    }

    // MARK: Pieces

    private func cover(_ side: CGFloat?) -> some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [track.source.color, track.source.color.mixed(with: .black, by: 0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: track.source.isYouTube ? "play.rectangle.fill" : "music.note")
                        .font(.system(size: (side ?? 80) * 0.36, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: (side ?? 100) * 0.24, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: reveal)
        .help("Open \(track.source.label)")
    }

    private var sourceBadge: some View {
        HStack(spacing: 5) {
            if track.isPlaying != false { Equalizer(color: art.onPrimaryContainer).frame(width: 12, height: 10) }
            Text(track.source.label).font(theme.type.label(11, .bold)).lineLimit(1)
        }
        .foregroundStyle(art.onPrimaryContainer)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(art.primaryContainer.opacity(0.85)))
        .fixedSize()
    }

    private func titles(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(track.title.isEmpty ? "Paused" : track.title)
                .font(theme.type.display(compact ? 15 : 19, .bold)).foregroundStyle(.white)
                .lineLimit(compact ? 1 : 2)
                .neonGlow(.white, radius: 3)
            if track.title.isEmpty {
                Text("Press play to carry on").font(theme.type.body(compact ? 11 : 13, .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            } else if !track.artist.isEmpty {
                Text(track.artist).font(theme.type.body(compact ? 11 : 13, .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
        }
    }

    @ViewBuilder private var progressLine: some View {
        if track.duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ProgressBar(value: track.position(at: context.date) / track.duration, tint: art.primary, wavy: playing)
            }
            .frame(height: 8)
        } else {
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var progress: some View {
        if track.duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let at = track.position(at: context.date)
                VStack(spacing: 3) {
                    ProgressBar(value: at / track.duration, tint: art.primary, wavy: playing, onSeek: { seek($0 * track.duration) })
                        .frame(height: 10)
                    HStack {
                        Text(Self.time(at))
                        Spacer()
                        Text("-" + Self.time(track.duration - at))
                    }
                    .font(theme.type.label(10, .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }

    private func controls(big: Bool) -> some View {
        HStack(spacing: big ? 14 : 10) {
            Spacer(minLength: 0)
            skipButton("backward.fill", big ? 40 : 32, action: previous)
            playButton(big ? 56 : 42)
            skipButton("forward.fill", big ? 40 : 32, action: next)
            Spacer(minLength: 0)
        }
    }

    private func skipButton(_ symbol: String, _ side: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.36, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(Circle().fill(.white.opacity(0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    /// Material's morphing play button: a rounded square while playing, a circle when paused.
    private func playButton(_ side: CGFloat) -> some View {
        Button(action: playPause) {
            Image(systemName: track.isPlaying == true ? "pause.fill" : track.isPlaying == false ? "play.fill" : "playpause.fill")
                .font(.system(size: side * 0.38, weight: .bold))
                .foregroundStyle(art.onPrimaryContainer)
                .frame(width: side * (playing ? 1.3 : 1), height: side)
                .background(RoundedRectangle(cornerRadius: playing ? side * 0.32 : side / 2, style: .continuous)
                    .fill(art.primaryContainer))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .neonGlow(art.primary, radius: 6)
                .animation(.spring(duration: 0.35, bounce: 0.3), value: playing)
        }
        .buttonStyle(.plain)
    }

    static func time(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// Material's wavy progress while playing, flat when paused; click it to jump.
struct ProgressBar: View {
    let value: Double
    var tint: Color = .white
    var wavy = false
    var onSeek: ((Double) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            M3WavyBar(progress: value, height: geo.size.height, wavy: wavy, color: tint, track: .white.opacity(0.25))
                .contentShape(Rectangle())
                .onTapGesture { location in onSeek?(min(max(location.x / max(geo.size.width, 1), 0), 1)) }
        }
    }
}

/// Three bouncing bars while music plays.
struct Equalizer: View {
    var color: Color = .white

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { i in
                    let speed: Double = 5 + Double(i) * 1.7
                    let phase: Double = sin(t * speed + Double(i) * 2)
                    let height: CGFloat = 6.5 + 3.5 * CGFloat(phase)
                    Capsule().fill(color).frame(height: height)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

extension MediaTrack {
    static func sample(playing: Bool = true) -> MediaTrack {
        MediaTrack(source: .spotify, title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming",
                   isPlaying: playing, position: 95, duration: 243)
    }
}

/// Edit Widget: where the music comes from, and the one setting that goes online.
struct NowPlayingOptions: View {
    @AppStorage("nowPlaying.lookup", store: AppEnvironment.defaults) private var lookup = true

    var body: some View {
        Toggle("Find album art online", isOn: $lookup)
        Text("Web players don't share their covers, so CleanSpace looks the song up on Apple's iTunes Search. Turn this off to keep song names on your Mac.")
            .font(.caption).foregroundStyle(.secondary)
        Text("Reads Spotify and Music, and Spotify, YouTube Music, YouTube and SoundCloud tabs in Chrome, Safari, Edge, Brave and Arc. macOS asks once per app.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
