import SwiftUI

/// The full-screen home: wallpaper shows through, widgets sit on a snapping grid.
struct HomeScreenView: View {
    let isPrimaryDisplay: Bool

    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var state: AppState
    /// Styles whose page of widgets is built. Pages stay alive when hidden, so a
    /// style switch only reveals a page instead of building every widget again.
    @State private var livePages: Set<String> = []
    /// The dark beat of the "lights down" transition.
    @State private var lightsDown = 0.0
    /// Measured width of the headline, to keep it on screen when it moves off centre.
    @State private var headlineWidth: CGFloat = 0

    /// How far the headline moves from the screen's centre to sit over the photo's
    /// open light, keeping it at least 40 pt from both edges.
    private func headlineShift(for style: Style, width: CGFloat) -> CGFloat {
        guard let center = home.headlineCenter(for: style) else { return 0 }
        let limit = max(0, width / 2 - 40 - headlineWidth / 2)
        return min(limit, max(-limit, center - width / 2))
    }

    var body: some View {
        // The style on screen: the active one, or the one the picker is previewing.
        let style = styles.shown
        let transition = styles.transition
        let shownIndex = styles.styles.firstIndex { $0.id == style.id } ?? 0
        let wallpaperKey = "\(style.id)|\(style.wallpaper.rawValue)|\(style.customWallpaperPath ?? "")|\(style.gradient?.hashValue ?? 0)|\(style.dim)"
        GeometryReader { geo in
            let metrics = HomeGridMetrics(size: geo.size, style: style)
            ZStack(alignment: .topLeading) {
                ZStack {
                    WallpaperView(style: style)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .id(wallpaperKey)
                        .transition(transition.wallpaperTransition)
                }
                .animation(transition.wallpaperAnimation, value: wallpaperKey)
                    .contentShape(Rectangle())
                    .onTapGesture { if home.isEditing { home.showingGallery = false } }
                    .contextMenu { desktopMenu }
                    // Draw every style's scene now, so switching later only swaps a picture.
                    .task(id: "\(Int(geo.size.width))x\(Int(geo.size.height))") { BakedWallpapers.shared.prepareAll(for: geo.size) }

                if isPrimaryDisplay {
                    ZStack(alignment: .topLeading) {
                        if style.headline != .none {
                            HeadlineView(style: style)
                                .fixedSize()
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headlineWidth = $0 }
                                .frame(width: geo.size.width)
                                .offset(x: headlineShift(for: style, width: geo.size.width), y: metrics.headlineTop)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                                .id("headline-\(style.id)")
                        }
                    }
                    .animation(transition.wallpaperAnimation, value: style.id)

                    if home.isEditing { GridDots(metrics: metrics) }

                    ForEach(Array(styles.styles.enumerated()).filter { livePages.contains($0.element.id) || $0.element.id == style.id },
                            id: \.element.id) { index, page in
                        let active = page.id == style.id
                        // Only the real active style's page holds the live, editable widgets.
                        let isCurrent = page.id == styles.activeID
                        let pageMetrics = active ? metrics : HomeGridMetrics(size: geo.size, style: page)
                        StylePage(style: page, widgets: isCurrent ? home.widgets : home.storedLayout(for: page.id),
                                  metrics: pageMetrics, isEditing: isCurrent && active && home.isEditing, home: home)
                            .equatable()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        .opacity(active ? 1 : 0)
                        .scaleEffect(active ? 1 : StyleTransition.hiddenScale(of: page))
                        .offset(x: active ? 0 : StyleTransition.hiddenOffset(of: page, side: index < shownIndex ? -1 : 1,
                                                                             width: geo.size.width))
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                        // Only the page's fade and move animate: an animated data change would rebuild every widget.
                        .animation(transition.pageAnimation(arriving: active), value: active)
                    }

                    if home.isEditing {
                        EditBar()
                            .frame(width: geo.size.width)
                            .offset(y: 34)
                    }
                    if home.showingGallery {
                        WidgetGallery()
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .overlay {
                Color.black.opacity(lightsDown).allowsHitTesting(false)
            }
            .onChange(of: style.id) {
                guard styles.transition == .throughBlack else { return }
                withAnimation(.easeIn(duration: 0.16)) { lightsDown = 0.92 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    withAnimation(.easeOut(duration: 0.42)) { lightsDown = 0 }
                }
            }
            .onAppear { if isPrimaryDisplay { home.updateScreen(geo.size) } }
            // Build the other styles' pages once things have settled after launch.
            .task(id: isPrimaryDisplay) {
                guard isPrimaryDisplay else { return }
                try? await Task.sleep(for: .seconds(4))
                let ids = styles.styles.map(\.id)
                home.storePresetLayouts(for: ids)
                livePages = Set(ids)
            }
            .onChange(of: styles.activeID) { _, id in livePages.insert(id) }
            .onChange(of: geo.size) { _, size in if isPrimaryDisplay { home.updateScreen(size) } }
            // Editing the style (headline, menu bar, Dock shape) changes the grid zone.
            .onChange(of: [metrics.columns, metrics.rows]) { _, grid in
                if isPrimaryDisplay, HomeGridMetrics.isUsable(geo.size) { home.updateGrid(columns: grid[0], rows: grid[1]) }
            }
        }
        .ignoresSafeArea()
        .onExitCommand { home.isEditing = false; home.showingGallery = false }
        .background {
            // ⌘Z undoes the last stretch or drag while editing.
            if home.isEditing {
                Button("Undo") { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { home.undoLastEdit() } }
                    .keyboardShortcut("z", modifiers: .command)
                    .hidden()
            }
        }
    }

    @ViewBuilder private var desktopMenu: some View {
        EditWidgetsButton()
        Divider()
        Menu("Style") {
            ForEach(styles.styles) { s in
                Button { state.applyStyle(s.id) } label: {
                    if s.id == styles.activeID { Label(s.name, systemImage: "checkmark") } else { Text(s.name) }
                }
            }
        }
        Divider()
        Button("Add Widget…") { home.isEditing = true; home.showingGallery = true }
        Divider()
        Button("All Apps") { state.openDrawer() }
        Button("Change Wallpaper…") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!)
        }
        Button("CleanSpace Settings…") { state.openSettings() }
    }
}

// MARK: - A style's page of widgets

/// One style's widgets. Equatable, so a style switch only redraws the pages
/// whose inputs changed (the one leaving and the one arriving).
private struct StylePage: View, Equatable {
    let style: Style
    let widgets: [WidgetInstance]
    let metrics: HomeGridMetrics
    let isEditing: Bool
    let home: HomeStore

    nonisolated static func == (a: StylePage, b: StylePage) -> Bool {
        a.style == b.style && a.widgets == b.widgets && a.metrics == b.metrics && a.isEditing == b.isEditing
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(widgets) { widget in
                WidgetContainer(widget: widget, metrics: metrics, style: style, isEditing: isEditing, home: home)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        // The page's own style, so switching styles leaves hidden pages untouched.
        .fontDesign(style.font.design)
        .tint(style.accent)
    }
}

// MARK: - Widget container (placement, drag, edit chrome)

private struct WidgetContainer: View {
    let widget: WidgetInstance
    let metrics: HomeGridMetrics
    let style: Style
    let isEditing: Bool
    /// Not observed: the page passes what changes (widget, editing), so a layout
    /// change elsewhere doesn't redraw every widget on every page.
    let home: HomeStore

    @State private var drag: CGSize = .zero
    @State private var showConfig = false
    /// Where the widget was when the current drag or stretch began.
    @State private var startRect: CellRect?

    var body: some View {
        let frame = metrics.frame(widget.rect)
        // While dragging, the card follows the pointer exactly; its cell (and the
        // neighbours) move underneath it.
        let follow: CGSize = {
            guard let start = startRect, drag != .zero else { return .zero }
            let moved = metrics.frame(start)
            return CGSize(width: drag.width - (frame.minX - moved.minX), height: drag.height - (frame.minY - moved.minY))
        }()
        StyledWidgetCard(widget: widget, size: frame.size, style: style) {
            WidgetContent(widget: widget)
        }
        .environment(\.isEditingWidgets, isEditing)
        .onChange(of: isEditing) { drag = .zero; startRect = nil }
        .overlay { if isEditing { editOverlay } }
        .onAppear { StyleTiming.appeared += 1 }
        .scaleEffect(drag == .zero ? 1 : 1.03)
        .shadow(color: .black.opacity(drag == .zero ? 0 : 0.3), radius: 16, y: 8)
        .offset(x: frame.minX + follow.width, y: frame.minY + follow.height)
        .zIndex(startRect == nil ? 0 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: widget.rect)
        .popover(isPresented: $showConfig, arrowEdge: .trailing) {
            WidgetConfigView(widget: widget)
        }
        // A long press anywhere on a widget starts editing, like the iPhone.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            guard !isEditing else { return }
            withAnimation(.easeOut(duration: 0.2)) { home.isEditing = true }
        })
        .contextMenu {
            EditWidgetsButton()
            Divider()
            Button("Widget Settings…") { showConfig = true }
            Menu("Size") { sizeButtons }
            Divider()
            Button("Remove Widget", role: .destructive) { home.remove(widget.id) }
        }
    }

    private var editOverlay: some View {
        ZStack(alignment: .topLeading) {
            // Captures drags so widget content doesn't react while editing.
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(DragGesture()
                    .onChanged { value in
                        let start = begin()
                        drag = value.translation
                        let dc = Int((value.translation.width / HomeGridMetrics.stride).rounded())
                        let dr = Int((value.translation.height / HomeGridMetrics.stride).rounded())
                        let col = min(max(0, start.col + dc), home.columns - start.w)
                        let row = min(max(0, start.row + dr), home.rows - start.h)
                        step(to: CellRect(col: col, row: row, w: start.w, h: start.h))
                    }
                    .onEnded { _ in finish() })
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .allowsHitTesting(false)

            ForEach(Corner.allCases, id: \.self) { corner in
                StretchHandle()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner.alignment)
                    .offset(x: corner.right ? 7 : -7, y: corner.bottom ? 7 : -7)
                    .gesture(DragGesture(coordinateSpace: .global)
                        .onChanged { value in stretch(corner, by: value.translation) }
                        .onEnded { _ in finish() })
            }

            Button { home.remove(widget.id) } label: {
                Image(systemName: "minus.circle.fill").font(.title2)
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
            }
            .buttonStyle(.plain)
            .offset(x: 10, y: -8)

            HStack(spacing: 6) {
                Menu { sizeButtons } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .menuStyle(.borderlessButton).fixedSize()
                Button { showConfig = true } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
            }
            .padding(6)
            .background(.regularMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .offset(x: -14, y: -12)
        }
    }

    // MARK: Drag and stretch

    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var right: Bool { self == .topRight || self == .bottomRight }
        var bottom: Bool { self == .bottomLeft || self == .bottomRight }
        var alignment: Alignment {
            switch self {
            case .topLeft: .topLeading
            case .topRight: .topTrailing
            case .bottomLeft: .bottomLeading
            case .bottomRight: .bottomTrailing
            }
        }
    }

    /// Starts an edit session on the first change of a gesture.
    private func begin() -> CellRect {
        // A gesture cancelled mid-way (Esc, Done) leaves startRect behind; the store
        // has closed that session, so this drag starts a new one.
        if let start = startRect, home.editingWidget == widget.id { return start }
        startRect = widget.rect
        home.beginEdit(widget.id)
        return widget.rect
    }

    private func step(to target: CellRect) {
        guard target != widget.rect else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { _ = home.updateEdit(to: target) }
    }

    /// Moves one corner by whole cells; the opposite corner stays put.
    private func stretch(_ corner: Corner, by t: CGSize) {
        let start = begin()
        let min = WidgetSize.minimum
        let dc = Int((t.width / HomeGridMetrics.stride).rounded())
        let dr = Int((t.height / HomeGridMetrics.stride).rounded())
        var left = start.col, right = start.col + start.w, top = start.row, bottom = start.row + start.h
        if corner.right { right = Swift.min(home.columns, Swift.max(left + min.w, right + dc)) }
        else { left = Swift.max(0, Swift.min(right - min.w, left + dc)) }
        if corner.bottom { bottom = Swift.min(home.rows, Swift.max(top + min.h, bottom + dr)) }
        else { top = Swift.max(0, Swift.min(bottom - min.h, top + dr)) }
        step(to: CellRect(col: left, row: top, w: right - left, h: bottom - top))
    }

    private func finish() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            drag = .zero
            startRect = nil
            home.endEdit()
        }
    }

    @ViewBuilder private var sizeButtons: some View {
        ForEach(widget.kind.sizes, id: \.self) { size in
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { home.setSize(widget.id, to: size) }
            } label: {
                if size == widget.size { Label(size.name, systemImage: "checkmark") } else { Text(size.name) }
            }
        }
    }
}

/// A round grip on a widget's corner for stretching it.
private struct StretchHandle: View {
    @State private var hovering = false
    var body: some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .scaleEffect(hovering ? 1.3 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .contentShape(Circle().inset(by: -6))
            .onHover { hovering = $0 }
    }
}

/// The widget surface, drawn in the active style's look, with an optional tint.
/// A card in the active style (previews, snapshots). The home screen uses
/// `StyledWidgetCard` with its page's style so cards don't follow every style change.
struct WidgetCard<Content: View>: View {
    let widget: WidgetInstance
    let size: CGSize
    @ViewBuilder var content: Content
    @EnvironmentObject private var styles: StyleStore

    var body: some View {
        StyledWidgetCard(widget: widget, size: size, style: styles.active) { content }
    }
}

struct StyledWidgetCard<Content: View>: View {
    let widget: WidgetInstance
    /// The card's exact size. Content is laid out inside it and clipped, so a
    /// widget can never spill over its neighbours or off the screen.
    let size: CGSize
    let style: Style
    @ViewBuilder var content: Content
    @State private var backdrop: WidgetBackdrop?

    var body: some View {
        let tokens = LookTokens(style: style)
        let shape = RoundedRectangle(cornerRadius: style.look == .neon ? 22 : 28, style: .continuous)
        let plain = widget.bool("plain", false)
        let shown = plain ? nil : backdrop
        // The app-band card: a band in the app's color, a body tinted from it.
        let palette = CardPalette.forStyle(style)
        let tint = WidgetTint(rawValue: widget.string("tint"))?.color
        let bandColor = tint ?? palette.band(widget.kind)
        // Widgets drawn like their app's own widget skip the shared band.
        let native = widget.kind.nativeLook
        let showBand = !native && widget.bool("band", true)
        let bandHeight: CGFloat = showBand ? (widget.size.design.h >= 4 ? 60 : 46) : 0
        // A picture behind the card always carries white text.
        let scheme: ColorScheme = shown != nil || palette.isDark ? .dark : .light
        let m3 = native ? GoogleSurface.scheme(seed: tint ?? style.seed, dark: scheme == .dark)
                        : WidgetCard<EmptyView>.scheme(band: bandColor, body: palette.body(bandColor), dark: scheme == .dark)
        let bodyFill = native ? m3.surfaceContainer : palette.body(bandColor)
        let theme = WidgetTheme(look: style.look, hue: m3.primary, isLight: scheme == .light,
                                font: style.font.design, hasBackdrop: shown != nil, m3: m3)
        let inner = CGSize(width: max(0, size.width - 2 * LookTokens.padding),
                           height: max(0, size.height - bandHeight - 2 * LookTokens.padding))
        VStack(spacing: 0) {
            Color.clear.frame(height: bandHeight)
            content
                .frame(width: inner.width, height: inner.height, alignment: .topLeading)
                .clipped()
                .padding(LookTokens.padding)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.widgetTheme, theme)
        .environment(\.cardHasBand, showBand)
        .environment(\.nativeLook, native)
        .tint(theme.ink)
        .onPreferenceChange(WidgetBackdropKey.self) { backdrop = $0 }
        .overlayPreferenceValue(BandInfoKey.self) { info in
            if showBand {
                VStack(spacing: 0) {
                    CardBand(kind: widget.kind, color: bandColor, height: bandHeight, info: info, theme: theme)
                    Spacer(minLength: 0)
                }
            }
        }
        .background {
            if let shown {
                BackdropView(backdrop: shown, look: style.look)
            } else {
                shape.fill(bodyFill)
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.12), radius: palette.isDark ? 18 : 10, y: 4)
        .environment(\.colorScheme, scheme)
    }
}

extension WidgetCard {
    /// Material roles seeded by the band, with surfaces matched to the card's body.
    static func scheme(band: Color, body: Color, dark: Bool) -> MaterialScheme {
        var m3 = MaterialScheme(seed: band, dark: dark)
        m3.surfaceContainer = body
        m3.surfaceContainerHigh = body.mixed(with: m3.onSurface, by: 0.07)
        m3.surfaceContainerHighest = body.mixed(with: m3.onSurface, by: 0.13)
        return m3
    }
}

/// Fill for widgets and the Dock, per look.
struct LookSurface<S: InsettableShape>: View {
    let look: WidgetLook
    let accent: Color
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch look {
        case .glass: shape.fill(.ultraThinMaterial)
        case .frost: shape.fill(.ultraThinMaterial).overlay(shape.fill(Color.white.opacity(scheme == .light ? 0.28 : 0.12)))
        case .dark: shape.fill(Color.black.opacity(0.58))
        case .light: shape.fill(Color.white.opacity(0.8))
        case .neon: shape.fill(Color.black.opacity(0.62)).overlay(shape.fill(accent.opacity(0.06)))
        }
    }
}

struct LookBorder<S: InsettableShape>: View {
    let look: WidgetLook
    let accent: Color
    let shape: S

    var body: some View {
        switch look {
        case .frost: shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8)
        case .neon: shape.strokeBorder(accent.opacity(0.85), lineWidth: 1.2)
        case .light: shape.strokeBorder(Color.black.opacity(0.06))
        default: shape.strokeBorder(Color.white.opacity(0.12))
        }
    }
}

/// Big type across the top of the screen (the "WEDNESDAY" look) or a greeting.
struct HeadlineView: View {
    let style: Style

    var body: some View {
        TimelineView(.everyMinute) { context in
            let color = LookTokens(style: style).headline
            VStack(spacing: 10) {
                switch style.headline {
                case .weekday:
                    Text(context.date.formatted(.dateTime.weekday(.wide)).uppercased())
                        .font(.system(size: 78, weight: .light))
                        .tracking(34)
                case .greeting:
                    Text(ClockWidget.greeting(hour: Calendar.current.component(.hour, from: context.date)))
                        .font(.system(size: 54, weight: .light))
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.title2.weight(.regular))
                        .opacity(0.8)
                case .none:
                    EmptyView()
                }
            }
            .foregroundStyle(color)
            .shadow(color: .black.opacity(color == .white ? 0.25 : 0), radius: 12, y: 2)
            .frame(maxWidth: .infinity)
        }
    }
}

enum WidgetTint: String, CaseIterable, Identifiable {
    case none = "", blue, purple, pink, red, orange, yellow, green, teal
    var id: String { rawValue }
    var title: String { self == .none ? "None" : rawValue.capitalized }
    var color: Color? {
        switch self {
        case .none: nil
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        }
    }
}

/// Routes a widget instance to its view.
struct WidgetContent: View {
    let widget: WidgetInstance

    var body: some View {
        switch widget.kind {
        case .clock: ClockWidget(widget: widget)
        case .weather: WeatherWidget(widget: widget)
        case .calendar: CalendarWidget(widget: widget)
        case .reminders: RemindersWidget(widget: widget)
        case .system: SystemWidget(widget: widget)
        case .notes: NotesWidget(widget: widget)
        case .todo: TodoWidget(widget: widget)
        case .workspaces: WorkspacesPanel()
        case .recents: RecentsPanel()
        case .inbox: InboxPanel()
        case .pomodoro: PomodoroWidget(widget: widget)
        case .nowPlaying: NowPlayingWidget(widget: widget)
        case .games: GameLibraryWidget(widget: widget)
        case .mail: MailWidget(widget: widget)
        case .tasks: GoogleTasksWidget(widget: widget)
        case .keep: KeepWidget(widget: widget)
        case .drive: DriveWidget(widget: widget)
        }
    }
}

// MARK: - Edit mode chrome

private struct GridDots: View {
    let metrics: HomeGridMetrics
    var body: some View {
        Canvas { ctx, _ in
            for c in 0..<metrics.columns {
                for r in 0..<metrics.rows {
                    let f = metrics.frame(CellRect(col: c, row: r, w: 1, h: 1))
                    ctx.fill(Path(roundedRect: f, cornerRadius: 12), with: .color(.white.opacity(0.06)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The way into (and out of) widget editing, first in both right-click menus.
private struct EditWidgetsButton: View {
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { home.isEditing.toggle() }
            if !home.isEditing { home.showingGallery = false }
        } label: {
            if home.isEditing {
                Label("Done Editing", systemImage: "checkmark")
            } else {
                Label("Edit Widgets", systemImage: "arrow.up.left.and.arrow.down.right")
            }
        }
    }
}

private struct EditBar: View {
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        HStack(spacing: 12) {
            Button { home.showingGallery = true } label: { Label("Add Widget", systemImage: "plus") }
            Button { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { home.arrangeAroundWallpaper() } } label: {
                Label("Arrange", systemImage: "wand.and.stars")
            }
            .help("Move the widgets to the quiet parts of the wallpaper")
            Menu("Reset") {
                Button("Default Layout") { home.resetLayout(kinds: HomeStore.defaultKinds) }
                Button("This Style's Widgets, Around the Wallpaper") {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { home.arrangeStylePlan() }
                }
                Button("Remove All Widgets", role: .destructive) { home.widgets = [] }
            }
            .fixedSize()
            Divider().frame(height: 16)
            Button("Done") { home.isEditing = false; home.showingGallery = false }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }
}

private struct WidgetGallery: View {
    @EnvironmentObject private var home: HomeStore
    @State private var full = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add a Widget").font(.title2.bold())
                Spacer()
                Button { home.showingGallery = false } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                ForEach(WidgetKind.allCases) { kind in
                    Button {
                        full = !home.add(kind)
                        if !full { home.showingGallery = false }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: kind.symbol).font(.title).foregroundStyle(.tint)
                            Text(kind.title).font(.headline)
                            Text(kind.summary).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            if full {
                Text("No room left. Remove or shrink a widget first.").foregroundStyle(.orange)
            }
        }
        .padding(22)
        .frame(width: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark)
        .shadow(radius: 30)
    }
}

// MARK: - Per-widget settings

private struct WidgetConfigView: View {
    let widget: WidgetInstance
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        Form {
            Section(widget.kind.title) {
                switch widget.kind {
                case .clock:
                    Picker("Face", selection: home.binding(widget.id, "face", default: "digital")) {
                        Text("Digital").tag("digital")
                        Text("Analog").tag("analog")
                    }
                    Picker("Time zone", selection: home.binding(widget.id, "timezone")) {
                        Text("This Mac").tag("")
                        Divider()
                        ForEach(ClockZone.cities, id: \.id) { Text($0.name).tag($0.id) }
                        // A zone typed in an older version stays selectable.
                        let current = widget.string("timezone")
                        if !current.isEmpty, !ClockZone.cities.contains(where: { $0.id == current }) {
                            Text(current).tag(current)
                        }
                    }
                    TextField("Label", text: home.binding(widget.id, "label"), prompt: Text("The city's name"))
                    Toggle("24-hour", isOn: home.boolBinding(widget.id, "24h", default: true))
                    Toggle("Seconds", isOn: home.boolBinding(widget.id, "seconds", default: false))
                    Toggle("Greeting", isOn: home.boolBinding(widget.id, "greeting", default: true))
                case .weather:
                    TextField("City", text: home.binding(widget.id, "city"), prompt: Text("Automatic"))
                    Text("Leave empty to follow where you are: your time zone's city, or your precise location once you allow it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Units", selection: home.binding(widget.id, "units", default: "")) {
                        Text("Automatic").tag("")
                        Text("Celsius").tag("c")
                        Text("Fahrenheit").tag("f")
                    }
                case .calendar:
                    Picker("Show", selection: home.binding(widget.id, "days", default: "3")) {
                        Text("Today").tag("1")
                        Text("3 days").tag("3")
                        Text("A week").tag("7")
                    }
                    Toggle("Month grid", isOn: home.boolBinding(widget.id, "month", default: false))
                    CalendarChoices(widgetID: widget.id)
                case .reminders:
                    Toggle("Show add field", isOn: home.boolBinding(widget.id, "add", default: true))
                case .system:
                    Toggle("CPU", isOn: home.boolBinding(widget.id, "cpu", default: true))
                    Toggle("Memory", isOn: home.boolBinding(widget.id, "memory", default: true))
                    Toggle("Disk", isOn: home.boolBinding(widget.id, "disk", default: true))
                    Toggle("Battery", isOn: home.boolBinding(widget.id, "battery", default: true))
                    Toggle("Network", isOn: home.boolBinding(widget.id, "network", default: true))
                    Toggle("Busiest apps", isOn: home.boolBinding(widget.id, "apps", default: true))
                    Text("Busiest apps show in the Tall and Large sizes. Click the widget to open Activity Monitor.")
                        .font(.caption).foregroundStyle(.secondary)
                case .notes:
                    Picker("Text size", selection: home.binding(widget.id, "fontSize", default: "14")) {
                        ForEach(["12", "14", "17", "22", "28"], id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Handwriting", isOn: home.boolBinding(widget.id, "hand", default: false))
                case .todo:
                    Toggle("Hide completed", isOn: home.boolBinding(widget.id, "hideDone", default: false))
                    TextField("Title", text: home.binding(widget.id, "title"), prompt: Text("To-Do"))
                case .pomodoro:
                    Picker("Focus", selection: home.binding(widget.id, "focus", default: "25")) {
                        ForEach(["15", "25", "45", "50"], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Picker("Break", selection: home.binding(widget.id, "rest", default: "5")) {
                        ForEach(["5", "10", "15"], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Picker("Daily goal", selection: home.binding(widget.id, "goal", default: "8")) {
                        ForEach(["4", "6", "8", "10", "12"], id: \.self) { Text("\($0) sessions").tag($0) }
                    }
                    Text("Every 4th break is a long one (15 min). You get a notification when a session or break ends.")
                        .font(.caption).foregroundStyle(.secondary)
                case .nowPlaying:
                    NowPlayingOptions()
                case .mail:
                    MailOptions(widgetID: widget.id)
                case .workspaces, .recents, .inbox, .games, .tasks, .drive, .keep:
                    Text("No options yet.").foregroundStyle(.secondary)
                }
            }
            Section("Appearance") {
                Toggle("Colored band", isOn: Binding(get: { widget.bool("band", true) },
                                                     set: { home.set(widget.id, "band", $0 ? "1" : "0") }))
                Picker("Color", selection: home.binding(widget.id, "tint")) {
                    ForEach(WidgetTint.allCases) { tint in
                        Text(tint == .none ? "Widget's own" : tint.title).tag(tint.rawValue)
                    }
                }
                if widget.kind == .weather || widget.kind == .nowPlaying {
                    Toggle(widget.kind == .weather ? "Sky background" : "Album art background",
                           isOn: Binding(get: { !widget.bool("plain", false) },
                                         set: { home.set(widget.id, "plain", $0 ? "0" : "1") }))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }
}
