import SwiftUI
import AppKit

/// Reads and controls Spotify / Music through AppleScript.
/// Only talks to a player that's already running (never launches one), and
/// only polls while at least one Now Playing widget is on screen.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    enum Player: String, CaseIterable {
        case spotify = "com.spotify.client"
        case music = "com.apple.Music"
        var appName: String { self == .spotify ? "Spotify" : "Music" }
    }

    struct Track: Equatable {
        let player: Player
        let title: String
        let artist: String
        let artwork: URL?
        let isPlaying: Bool
        let position: Double
        let duration: Double
    }

    @Published private(set) var track: Track?
    @Published private(set) var needsPermission: Player?

    private var viewers = 0
    private var timer: Timer?

    func attach() {
        viewers += 1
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

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    private var runningPlayers: [Player] {
        Player.allCases.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.rawValue).isEmpty }
    }

    func refresh() {
        var found: Track?
        for player in runningPlayers {
            guard let t = read(player) else { continue }
            if t.isPlaying { found = t; break }
            if found == nil { found = t }
        }
        if found != track { track = found }
    }

    private func read(_ player: Player) -> Track? {
        let artwork = player == .spotify ? "(artwork url of t)" : "\"\""
        let duration = player == .spotify ? "((duration of t) / 1000)" : "(duration of t)"
        let source = """
        tell application "\(player.appName)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & \(artwork) & linefeed & (player state as string) & linefeed & (player position as string) & linefeed & (\(duration) as string)
        end tell
        """
        guard let output = run(source, player: player), !output.isEmpty else { return nil }
        let parts = output.components(separatedBy: "\n")
        guard parts.count >= 6 else { return nil }
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return Track(player: player, title: parts[0], artist: parts[1],
                     artwork: parts[2].isEmpty ? nil : URL(string: parts[2]),
                     isPlaying: parts[3] == "playing", position: number(parts[4]), duration: number(parts[5]))
    }

    private func command(_ verb: String) {
        guard let player = track?.player ?? runningPlayers.first else { return }
        _ = run("tell application \"\(player.appName)\" to \(verb)", player: player)
        refresh()
    }

    private func run(_ source: String, player: Player) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let code = error?[NSAppleScript.errorNumber] as? Int {
            if code == -1743 { needsPermission = player }   // user hasn't allowed Automation
            return nil
        }
        if needsPermission == player { needsPermission = nil }
        return result?.stringValue
    }
}

struct NowPlayingWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var player = NowPlaying.shared

    var body: some View {
        Group {
            if let track = player.track {
                content(track)
            } else if let needs = player.needsPermission {
                WidgetEmptyState(symbol: "lock", title: "Allow CleanSpace to control \(needs.appName)",
                                 actionTitle: "Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            } else {
                WidgetEmptyState(symbol: "music.note", title: "Nothing playing",
                                 actionTitle: widget.size == .small ? nil : "Open Music") { Self.openPlayer() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { player.attach() }
        .onDisappear { player.detach() }
    }

    /// Spotify if installed, otherwise Music.
    private static func openPlayer() {
        let ws = NSWorkspace.shared
        guard let url = ws.urlForApplication(withBundleIdentifier: "com.spotify.client")
                ?? ws.urlForApplication(withBundleIdentifier: "com.apple.Music") else { return }
        ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @ViewBuilder private func content(_ t: NowPlaying.Track) -> some View {
        let small = widget.size == .small
        let large = widget.size.h >= 4
        VStack(alignment: .leading, spacing: 8) {
            if large {
                artwork(t).frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
            }
            HStack(spacing: 10) {
                if !large { artwork(t).frame(width: small ? 56 : 72, height: small ? 56 : 72) }
                if !small || large { info(t) }
            }
            if small && !large { info(t) }
            if t.duration > 0 {
                ProgressView(value: min(t.position / t.duration, 1)).controlSize(.mini)
            }
            controls(t)
        }
    }

    private func artwork(_ t: NowPlaying.Track) -> some View {
        Group {
            if let url = t.artwork {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
            } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t.player.rawValue) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().scaledToFit().padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func info(_ t: NowPlaying.Track) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(t.title).font(.callout.weight(.semibold)).lineLimit(1)
            Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func controls(_ t: NowPlaying.Track) -> some View {
        HStack {
            Spacer()
            Button(action: player.previous) { Image(systemName: "backward.fill") }
            Button(action: player.playPause) {
                Image(systemName: t.isPlaying ? "pause.fill" : "play.fill").font(.title3)
            }
            Button(action: player.next) { Image(systemName: "forward.fill") }
            Spacer()
        }
        .buttonStyle(.borderless)
    }
}
