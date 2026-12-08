import SwiftUI
import AppKit
import CoreServices

enum GameDetector {
    static let launchers: Set<String> = [
        "com.nvidia.gfnpc.mall", "com.valvesoftware.steam", "com.epicgames.EpicGamesLauncher",
        "net.battle.app", "com.blizzard.bna", "com.apple.games", "com.mojang.minecraftlauncher",
        "com.codeweavers.CrossOver", "com.heroicgameslauncher.hgl", "com.gog.galaxy",
    ]

    static func isGame(_ app: AppEntry) -> Bool {
        app.category == "Games" || launchers.contains(app.bundleID ?? "")
    }

    static func isLauncher(_ app: AppEntry) -> Bool { launchers.contains(app.bundleID ?? "") }

    /// When the app was last opened, as Spotlight remembers it.
    static func lastPlayed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// Most recently played first; never-played games after, by name.
    static func ordered(_ games: [AppEntry], played: [String: Date]) -> [AppEntry] {
        games.sorted { a, b in
            switch (played[a.path], played[b.path]) {
            case let (x?, y?): x > y
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }
}

struct GameLibraryWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var catalog: AppCatalog
    @EnvironmentObject private var dock: DockModel
    @State private var played: [String: Date] = [:]

    private var games: [AppEntry] { catalog.apps.filter(GameDetector.isGame) }

    var body: some View {
        GamesContent(games: GameDetector.ordered(games, played: played), played: played, size: widget.size,
                     scanning: catalog.apps.isEmpty, open: { dock.open($0.path) },
                     isPinned: { dock.isPinned($0.path) },
                     togglePin: { dock.isPinned($0.path) ? dock.unpin($0.path) : dock.pin($0.path) })
            .onAppear { if catalog.apps.isEmpty { catalog.reload() } }
            .task(id: games.map(\.path)) {
                var dates: [String: Date] = [:]
                for game in games { dates[game.path] = GameDetector.lastPlayed(game.path) }
                played = dates
            }
    }
}

struct GamesContent: View {
    let games: [AppEntry]
    var played: [String: Date] = [:]
    let size: WidgetSize
    var scanning = false
    var open: (AppEntry) -> Void = { _ in }
    var isPinned: (AppEntry) -> Bool = { _ in false }
    var togglePin: (AppEntry) -> Void = { _ in }
    @Environment(\.widgetTheme) private var theme

    private var isSmall: Bool { size.w < 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "Games", systemImage: "gamecontroller.fill") {
                if !games.isEmpty { Text("\(games.count)").font(.headline).foregroundStyle(.secondary) }
            }
            if games.isEmpty {
                WidgetEmptyState(symbol: "gamecontroller",
                                 title: scanning ? "Looking for games…" : "No games yet. Install a game, or a launcher like Steam or GeForce NOW.",
                                 actionTitle: scanning ? nil : "Open App Store") {
                    NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/mac/genre/games")!)
                }
            } else if isSmall {
                featured(games[0], compact: true)
            } else if size.h < 4 {
                // Short: the last game on a row of its own, the rest beside it.
                HStack(alignment: .top, spacing: 14) {
                    featuredRow(games[0]).frame(width: 196, alignment: .leading)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], alignment: .leading, spacing: 10) {
                        ForEach(games.dropFirst()) { tile($0) }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    featured(games[0], compact: false).frame(width: 150)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], alignment: .leading, spacing: 10) {
                        ForEach(games.dropFirst()) { tile($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The game you played last, big, with a Play button.
    private func featured(_ game: AppEntry, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                .resizable().interpolation(.high)
                .frame(width: compact ? 54 : 64, height: compact ? 54 : 64)
                .shadow(color: theme.hue.opacity(0.5), radius: 10)
            Text(game.name).font(.callout.weight(.bold)).lineLimit(1)
            Text(playedText(game)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            playButton(game)
        }
        .contextMenu { pinButton(game) }
    }

    /// Icon beside the name, for widgets two cells tall.
    private func featuredRow(_ game: AppEntry) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                .resizable().interpolation(.high).frame(width: 52, height: 52)
                .shadow(color: theme.hue.opacity(0.5), radius: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(game.name).font(.callout.weight(.bold)).lineLimit(1)
                Text(playedText(game)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                playButton(game)
            }
        }
        .contextMenu { pinButton(game) }
    }

    private func playButton(_ game: AppEntry) -> some View {
        Button { open(game) } label: {
            Label(played[game.path] == nil ? "Play" : "Continue", systemImage: "play.fill")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .foregroundStyle(.white)
                .background(theme.hue.gradient, in: Capsule())
                .neonGlow(radius: 6)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ game: AppEntry) -> some View {
        GameTile(game: game, running: isRunning(game)) { open(game) }
            .contextMenu { pinButton(game) }
    }

    private func pinButton(_ game: AppEntry) -> some View {
        Button(isPinned(game) ? "Remove from Dock" : "Add to Dock") { togglePin(game) }
    }

    private func isRunning(_ game: AppEntry) -> Bool {
        guard let id = game.bundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    private func playedText(_ game: AppEntry) -> String {
        if isRunning(game) { return "Playing now" }
        if GameDetector.isLauncher(game) && played[game.path] == nil { return "Launcher" }
        guard let date = played[game.path] else { return "Not played yet" }
        return "Played " + date.formatted(.relative(presentation: .named))
    }
}

/// An icon that lifts and glows under the pointer.
private struct GameTile: View {
    let game: AppEntry
    let running: Bool
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button(action: open) {
            VStack(spacing: 4) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                    .resizable().interpolation(.high).frame(width: 46, height: 46)
                    .shadow(color: hovering ? theme.hue.opacity(0.7) : .clear, radius: 8)
                    .scaleEffect(hovering ? 1.08 : 1)
                Text(game.name).font(.caption2).lineLimit(1)
                Circle().fill(running ? theme.hue : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(duration: 0.25)) { hovering = h } }
        .help(game.name)
    }
}
