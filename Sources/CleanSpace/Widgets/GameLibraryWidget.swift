import SwiftUI

enum GameDetector {
    static let launchers: Set<String> = [
        "com.nvidia.gfnpc.mall", "com.valvesoftware.steam", "com.epicgames.EpicGamesLauncher",
        "net.battle.app", "com.blizzard.bna", "com.apple.games", "com.mojang.minecraftlauncher",
        "com.codeweavers.CrossOver", "com.heroicgameslauncher.hgl", "com.gog.galaxy",
    ]

    static func isGame(_ app: AppEntry) -> Bool {
        app.category == "Games" || launchers.contains(app.bundleID ?? "")
    }
}

struct GameLibraryWidget: View {
    let widget: WidgetInstance
    @EnvironmentObject private var catalog: AppCatalog
    @EnvironmentObject private var dock: DockModel

    private var games: [AppEntry] {
        catalog.apps.filter(GameDetector.isGame).sorted { a, b in
            // Launchers first, then games by name.
            let la = GameDetector.launchers.contains(a.bundleID ?? ""), lb = GameDetector.launchers.contains(b.bundleID ?? "")
            return la != lb ? la : a.name < b.name
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "Games", systemImage: "gamecontroller") {
                Text("\(games.count)").font(.headline)
            }
            if games.isEmpty {
                Text(catalog.apps.isEmpty ? "Looking for games…" : "No games found. Install a game or a launcher like Steam or GeForce NOW.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], spacing: 10) {
                    ForEach(games) { game in
                        Button { dock.open(game.path) } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                                    .resizable().interpolation(.high).frame(width: 52, height: 52)
                                Text(game.name).font(.caption).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(dock.isPinned(game.path) ? "Remove from Dock" : "Add to Dock") {
                                dock.isPinned(game.path) ? dock.unpin(game.path) : dock.pin(game.path)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if catalog.apps.isEmpty { catalog.reload() } }
    }
}
