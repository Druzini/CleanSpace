import SwiftUI

/// A suggestion ready to show: its style and its widgets, placed around the photo.
struct DeskDraft: Equatable {
    var recipe: DeskRecipe
    var style: Style
    var widgets: [WidgetInstance]
}

extension AppState {
    /// Reads what the rules need from this Mac. Slow parts run off the main thread.
    func assemblyContext() async -> RecipeMaker.Context {
        let apps = await Task.detached(priority: .userInitiated) { UsageScan.read() }.value
        let library = PhotoLibrary.shared
        await library.addStarterPhotos()
        let used = Set(styles.styles.compactMap(\.customWallpaperPath))
        let photos = library.photos.compactMap { photo -> PhotoChoice? in
            guard let a = library.analyses[photo.id] else { return nil }
            return PhotoChoice(id: photo.id, luminance: a.luminance,
                               busyness: a.interest.reduce(0, +) / Double(max(1, a.interest.count)),
                               colorfulness: a.colorfulness, pixelWidth: photo.pixelWidth, isUsed: used.contains(library.url(of: photo).path))
        }
        return RecipeMaker.Context(apps: apps, hasGoogle: GoogleAccount.shared.isSignedIn, photos: photos,
                                   currentDock: DockOrdering.systemDockApps(), browser: DockDefaults.defaultBrowser())
    }

    func draft(_ recipe: DeskRecipe) -> DeskDraft {
        let library = PhotoLibrary.shared
        let path = library.photos.first { $0.id == recipe.photoID }.map { library.url(of: $0).path }
        let style = recipe.style(id: "custom-" + UUID().uuidString.prefix(8).lowercased(), photoPath: path)
        return DeskDraft(recipe: recipe, style: style, widgets: home.arrangement(of: recipe.plan, for: style))
    }

    /// Saves the suggestion as a style of its own; the user's other styles stay as they are.
    @discardableResult
    func install(_ draft: DeskDraft) -> String {
        var style = draft.style
        let names = Set(styles.styles.map(\.name))
        var n = 2
        while names.contains(style.name) { style.name = "\(draft.style.name) \(n)"; n += 1 }
        home.install(draft.widgets, for: style.id)
        dock.install(draft.recipe.dock.filter { FileManager.default.fileExists(atPath: $0) }, for: style.id)
        styles.styles.append(style)
        return style.id
    }

    /// macOS exactly as it was. CleanSpace stays in the menu bar, ready to come back.
    func restoreMac() {
        takeover.disable()
        settings.desktopLayerEnabled = false
        applySystemSide()
    }
}

/// A desktop in miniature: the real wallpaper, headline, widgets and Dock at their real
/// size, scaled down. Widgets that need a permission or the network show sample content.
struct DeskPreview: View {
    let style: Style
    let widgets: [WidgetInstance]
    let dock: [String]
    let screen: CGSize
    let width: CGFloat

    var body: some View {
        let scale = width / max(screen.width, 1)
        let metrics = HomeGridMetrics(size: screen, style: style)
        ZStack(alignment: .topLeading) {
            WallpaperView(style: style).frame(width: screen.width, height: screen.height)
            if style.headline != .none {
                HeadlineView(style: style).frame(width: screen.width).offset(y: metrics.headlineTop)
            }
            ForEach(widgets) { widget in
                let frame = metrics.frame(widget.rect)
                StyledWidgetCard(widget: widget, size: frame.size, style: style) { SampleWidget(widget: widget) }
                    .offset(x: frame.minX, y: frame.minY)
            }
            .fontDesign(style.font.design)
            .tint(style.accent)
            HStack(spacing: 10) {
                ForEach(dock, id: \.self) { path in
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high).frame(width: 58, height: 58)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.black.opacity(0.4), in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous))
            .frame(width: screen.width, height: screen.height, alignment: .bottom)
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .clipped()
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: width, height: screen.height * scale, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(style.name): " + widgets.map(\.kind.title).joined(separator: ", "))
    }
}

/// A widget in the preview: never asks for anything, never controls anything.
private struct SampleWidget: View {
    let widget: WidgetInstance

    var body: some View {
        switch widget.kind {
        case .weather where !LocationProvider.shared.isAuthorized:
            WeatherNative(report: .sample(fahrenheit: WeatherUnits.fahrenheit(setting: "")), size: widget.size.design)
        case .calendar where !EventService.shared.hasCalendar:
            CalendarNative(agenda: .sample(), size: widget.size.design, now: Date())
        case .nowPlaying:
            MediaNativeIdle(size: widget.size.design)
        default:
            WidgetContent(widget: widget)
        }
    }
}
