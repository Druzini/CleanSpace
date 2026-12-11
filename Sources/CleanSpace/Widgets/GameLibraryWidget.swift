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
        GamesContent(games: GameDetector.ordered(games, played: played), played: played, size: widget.size.design,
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
            if !isSmall || games.isEmpty {
                M3Header(title: "Games", symbol: "gamecontroller.fill") {
                    if !games.isEmpty { M3Chip(text: "\(games.count)", tonal: true) }
                }
            }
            if games.isEmpty {
                M3EmptyState(symbol: "gamecontroller.fill",
                             title: scanning ? "Looking for games…" : "No games yet. Install a game, or a launcher like Steam or GeForce NOW.",
                             actionTitle: scanning ? nil : "Open App Store",
                             action: { NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/mac/genre/games")!) },
                             compact: isSmall)
            } else if isSmall {
                featured(games[0], compact: true)
            } else if size.h < 4 {
                // Short: the last game on a row of its own, the rest beside it.
                HStack(alignment: .top, spacing: 8) {
                    featuredRow(games[0]).frame(width: 210, alignment: .leading)
                    tiles(rows: 1)
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    featured(games[0], compact: false).frame(width: 156)
                    tiles(rows: 3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A game's icon resting on a soft scalloped shape.
    private func icon(_ game: AppEntry, _ side: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
            .resizable().interpolation(.high)
            .frame(width: side, height: side)
            .padding(side * 0.12)
            .background(ExpressiveShape(kind: .sunny).fill(theme.m3.onPrimaryContainer.opacity(0.1)))
    }

    /// The game you played last, big, on a tonal hero tile with a Play button.
    private func featured(_ game: AppEntry, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            icon(game, compact ? 50 : 60)
            Spacer(minLength: 2)
            Text(game.name).font(theme.type.title(compact ? 14 : 15)).foregroundStyle(theme.m3.onPrimaryContainer).lineLimit(1)
            Text(playedText(game)).font(theme.type.body(11, .medium)).foregroundStyle(theme.m3.onPrimaryContainer.opacity(0.75)).lineLimit(1)
            playButton(game).padding(.top, 4)
        }
        .padding(compact ? 0 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if !compact { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.m3.primaryContainer) }
        }
        .contextMenu { pinButton(game) }
    }

    /// Icon beside the name, with a round play button, for widgets two cells tall.
    private func featuredRow(_ game: AppEntry) -> some View {
        HStack(alignment: .center, spacing: 8) {
            icon(game, 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.name).font(theme.type.title(14)).foregroundStyle(theme.m3.onPrimaryContainer).lineLimit(1)
                Text(playedText(game)).font(theme.type.body(11, .medium)).foregroundStyle(theme.m3.onPrimaryContainer.opacity(0.75)).lineLimit(1)
            }
            Spacer(minLength: 0)
            M3IconButton(symbol: "play.fill", size: 38, prominent: true, shape: .cookie9) { open(game) }
                .help(played[game.path] == nil ? "Play" : "Continue")
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.m3.primaryContainer))
        .contextMenu { pinButton(game) }
    }

    private func playButton(_ game: AppEntry) -> some View {
        M3Button(title: played[game.path] == nil ? "Play" : "Continue", symbol: "play.fill", filled: true) { open(game) }
            .fixedSize()
    }

    /// The rest of the library as tonal tiles; one row shows as many whole tiles as fit.
    @ViewBuilder private func tiles(rows: Int) -> some View {
        let rest = Array(games.dropFirst())
        if rows == 1 {
            ViewThatFits(in: .horizontal) {
                ForEach((0...rest.count).reversed(), id: \.self) { n in
                    HStack(spacing: 4) { ForEach(rest.prefix(n)) { tile($0).frame(width: 78) } }
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            grid(rest)
        }
    }

    private func grid(_ rest: [AppEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 4)], alignment: .leading, spacing: 4) {
            ForEach(rest) { tile($0) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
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
                    .resizable().interpolation(.high).frame(width: 40, height: 40)
                    .scaleEffect(hovering ? 1.08 : 1)
                HStack(spacing: 3) {
                    if running { Circle().fill(theme.m3.primary).frame(width: 5, height: 5) }
                    Text(game.name).font(theme.type.label(10, .semibold)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: hovering ? 22 : 14, style: .continuous)
                .fill(hovering ? theme.m3.surfaceContainerHighest : theme.m3.surfaceContainerHigh))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(duration: 0.25)) { hovering = h } }
        .help(game.name)
    }
}
