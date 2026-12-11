import AppKit
import SwiftUI

extension MediaSource {
    /// Whose widget this is: the service's own mark goes in the corner.
    var brand: AppBrand {
        switch self {
        case .spotify, .web(.spotify, _): .spotify
        case .music: .music
        case .web(.youTubeMusic, _): .youTubeMusic
        case .web(.youTube, _): .youTube
        case .web(.soundCloud, _): .soundCloud
        }
    }
}

/// The player drawn like Spotify's own widget: a dark card in the cover's
/// color, the service's logo in the corner, the cover, the song, and a white
/// play button. Apple Music keeps its blurred-cover card.
struct MediaNative: View {
    let track: MediaTrack
    let size: WidgetSize
    var artwork: NSImage?
    var color: Color?
    var playPause: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var reveal: () -> Void = {}

    private var tint: Color { color ?? track.source.color }
    private var playing: Bool { track.isPlaying != false }

    var body: some View {
        Group {
            if size.h >= 4 { large } else if size.w >= 4 { medium } else { small }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .widgetBackdrop(backdrop)
    }

    private var backdrop: WidgetBackdrop {
        if track.source == .music, let artwork { return .picture("art-" + track.key, artwork, tint: tint) }
        // Spotify's widget: one deep color pulled from the cover.
        let base = tint.mixed(with: .black, by: 0.55)
        return .gradient("np-native-" + track.key, [base, tint.mixed(with: .black, by: 0.72)])
    }

    // 2×2
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                cover(64)
                Spacer(minLength: 0)
                AppLogo(brand: track.source.brand, size: 22)
            }
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 6) {
                titles(13, 11)
                Spacer(minLength: 0)
                play(34)
            }
        }
    }

    // 4×2
    private var medium: some View {
        GeometryReader { geo in
        HStack(spacing: 14) {
            // The cover is as tall as the card; the rest gets what's left.
            cover(min(geo.size.height, geo.size.width * 0.42))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    titles(15, 12)
                    Spacer(minLength: 6)
                    AppLogo(brand: track.source.brand, size: 22)
                }
                Spacer(minLength: 6)
                progress
                controls(play: 36, gap: 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        }
    }

    // 4×4
    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                cover(nil).aspectRatio(1, contentMode: .fit).frame(maxHeight: 170)
                Spacer(minLength: 0)
                AppLogo(brand: track.source.brand, size: 26)
            }
            titles(18, 13)
            Spacer(minLength: 0)
            progress
            controls(play: 52)
        }
    }

    private func cover(_ side: CGFloat?) -> some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: track.source.isYouTube ? "play.rectangle.fill" : "music.note")
                        .font(.system(size: (side ?? 90) * 0.34, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(width: side, height: side)
        // Spotify keeps covers nearly square.
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        .contentShape(Rectangle())
        .onTapGesture(perform: reveal)
        .help("Open \(track.source.label)")
    }

    private func titles(_ big: CGFloat, _ small: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title.isEmpty ? "Paused" : track.title)
                .font(.system(size: big, weight: .bold)).foregroundStyle(.white).lineLimit(2)
            Text(track.title.isEmpty ? "Press play to carry on" : track.artist)
                .font(.system(size: small, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }

    @ViewBuilder private var progress: some View {
        if track.duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let at = track.position(at: context.date)
                VStack(spacing: 3) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.25))
                            Capsule().fill(.white).frame(width: geo.size.width * min(1, at / track.duration))
                        }
                    }
                    .frame(height: 3)
                    HStack {
                        Text(NowPlayingContent.time(at))
                        Spacer()
                        Text(NowPlayingContent.time(track.duration))
                    }
                    .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func controls(play side: CGFloat, gap: CGFloat? = nil) -> some View {
        HStack(spacing: gap ?? side * 0.5) {
            Spacer(minLength: 0)
            skip("backward.end.fill", side, previous)
            play(side)
            skip("forward.end.fill", side, next)
            Spacer(minLength: 0)
        }
    }

    private func skip(_ symbol: String, _ side: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: side * 0.4, weight: .semibold)).foregroundStyle(.white)
                .frame(width: side * 0.8, height: side * 0.8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func play(_ side: CGFloat) -> some View {
        Button(action: playPause) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: side * 0.4, weight: .bold)).foregroundStyle(.black)
                .offset(x: playing ? 0 : side * 0.03)
                .frame(width: side, height: side)
                .background(Circle().fill(.white))
        }
        .buttonStyle(.plain)
    }
}

/// Nothing playing: the player's logo and a way to open it.
struct MediaNativeIdle: View {
    let size: WidgetSize
    @Environment(\.widgetTheme) private var theme

    private var player: (brand: AppBrand, name: String, url: URL)? {
        let ws = NSWorkspace.shared
        if let url = ws.urlForApplication(withBundleIdentifier: "com.spotify.client") { return (.spotify, "Spotify", url) }
        if let url = ws.urlForApplication(withBundleIdentifier: "com.apple.Music") { return (.music, "Music", url) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                AppLogo(brand: player?.brand ?? .spotify, size: 22)
                Text(player?.name ?? "Music").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.m3.onSurface)
                Spacer()
            }
            Spacer(minLength: 0)
            Text("Nothing playing").font(.system(size: size.h >= 4 ? 18 : 15, weight: .bold)).foregroundStyle(theme.m3.onSurface)
            if size != .small.design {
                Text("Play something in Spotify or Music, or in Spotify, YouTube Music or SoundCloud in your browser.")
                    .font(.system(size: 11)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(2)
            }
            if let player, size != .small.design {
                Button { NSWorkspace.shared.openApplication(at: player.url, configuration: .init()) } label: {
                    Label("Open \(player.name)", systemImage: "play.fill").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .foregroundStyle(theme.m3.onPrimary)
                        .background(Capsule().fill(theme.m3.primary))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
