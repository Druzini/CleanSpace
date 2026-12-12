import AppKit
import SwiftUI
import Combine

/// CleanSpace's Dock: a non-activating panel at Dock level, centered at the
/// bottom of the primary display, sized to its content. Its shape comes from
/// the active style (floating, taskbar, or auto-hide).
@MainActor
final class DockController {
    private let state: AppState
    private var panel: NSPanel?
    private var contentSize = CGSize(width: 400, height: 90)
    private var screenObserver: NSObjectProtocol?
    private var styleObserver: AnyCancellable?
    private var mouseTimer: Timer?
    private var revealed = true
    private(set) var isVisible = false
    /// The front app is in a full-screen space: the bar hides until the pointer reaches the bottom.
    private(set) var isFullScreen = false
    private var fullScreenWatch: [NSObjectProtocol] = []
    private var fullScreenTimer: Timer?

    init(state: AppState) {
        self.state = state
        styleObserver = state.styles.activeDockShape.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateMode() }
        }
    }

    /// Called when the bar's size or mode changes (so windows can make room).
    var onLayoutChange: () -> Void = {}

    /// Space to keep clear for the bar at the bottom of the main display, or nil
    /// when it's hidden or auto-hides (then windows may use the full height).
    var reservedHeight: CGFloat? {
        let style = state.styles.active
        guard isVisible, !isFullScreen, style.dockShape != .autoHide else { return nil }
        let headroom = DockLayout.headroom(style.dockShape, iconSize: state.dock.iconSize, magnify: state.dock.magnify)
        return bottomInset(style.dockShape) + contentSize.height - headroom
    }

    /// The bar itself (without the transparent headroom above it) when it's on screen,
    /// in screen coordinates.
    var barFrame: CGRect? {
        guard isVisible, revealed, let screen = NSScreen.screens.first else { return nil }
        let style = state.styles.active
        let headroom = DockLayout.headroom(style.dockShape, iconSize: state.dock.iconSize, magnify: state.dock.magnify)
        let width = floor(contentSize.width)   // same rounding as position(animated:)
        return CGRect(x: round(screen.frame.midX - width / 2), y: screen.frame.minY + bottomInset(style.dockShape),
                      width: width, height: floor(contentSize.height) - headroom)
    }

    /// Top edge of the Dock bar, so the style picker can sit right above it.
    var barTop: CGFloat {
        guard let screen = NSScreen.screens.first else { return 120 }
        let style = state.styles.active
        let headroom = DockLayout.headroom(style.dockShape, iconSize: state.dock.iconSize, magnify: state.dock.magnify)
        return screen.frame.minY + bottomInset(style.dockShape) + contentSize.height - headroom
    }

    /// Edge shapes sit flush on the screen's bottom edge; the others float just above it.
    private func bottomInset(_ shape: DockShape) -> CGFloat { shape.isEdge ? 0 : 4 }

    func show() {
        if panel == nil { panel = makePanel() }
        isVisible = true
        panel?.orderFrontRegardless()
        updateMode()
        watchFullScreen()
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.position(animated: false) } }
        }
    }

    func hide() {
        isVisible = false
        stopTracking()
        panel?.orderOut(nil)
    }

    /// Keeps an auto-hiding Dock up while the style picker is open.
    func setPinnedOpen(_ open: Bool) {
        pinnedOpen = open
        if open { setRevealed(true) }
    }
    private var pinnedOpen = false
    /// When the Dock was first seen away from where it should be.
    private var offSince: Date?

    private func updateMode() {
        guard isVisible else { return }
        if state.styles.active.dockShape == .autoHide || isFullScreen {  // hides until the pointer reaches the bottom
            startTracking()
            setRevealed(false)
        } else {
            stopTracking()
            setRevealed(true)
        }
    }

    // Full screen: checked when apps or spaces change, and once a second as a backstop.
    private func watchFullScreen() {
        guard fullScreenWatch.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            fullScreenWatch.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshFullScreen()
                    // The space animation finishes after the notification.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.refreshFullScreen() }
                }
            })
        }
        fullScreenTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFullScreen() }
        }
        refreshFullScreen()
    }

    private func refreshFullScreen() {
        guard isVisible else { return }
        let now = FullScreenDetector.frontAppIsFullScreen()
        guard now != isFullScreen else { return keepOnScreen() }
        isFullScreen = now
        Log.app.notice("dock: full screen \(now ? "on" : "off", privacy: .public)")
        updateMode()
    }

    /// Once a second: a Dock that should be showing is showing, whatever happened to its window.
    private func keepOnScreen() {
        guard state.styles.active.dockShape != .autoHide, !isFullScreen, let panel,
              let screen = NSScreen.screens.first else { return }
        let target = round(screen.frame.minY + bottomInset(state.styles.active.dockShape))
        guard !revealed || !panel.isVisible || abs(panel.frame.minY - target) > 1 else { offSince = nil; return }
        // It may just be sliding in: step in only when it stays away.
        guard let since = offSince else { offSince = Date(); return }
        guard Date().timeIntervalSince(since) > 0.7 else { return }
        offSince = nil
        Log.app.notice("dock: was off screen (revealed \(self.revealed), visible \(panel.isVisible), y \(Int(panel.frame.minY))), showing it")
        stopTracking()
        revealed = true
        position(animated: false)
        panel.orderFrontRegardless()
        onLayoutChange()
    }

    private func setRevealed(_ value: Bool) {
        revealed = value
        position(animated: true)
        onLayoutChange()
    }

    // Auto-hide: poll the pointer (cheap, and needs no permissions).
    private func startTracking() {
        guard mouseTimer == nil else { return }
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
    }

    private func stopTracking() {
        mouseTimer?.invalidate()
        mouseTimer = nil
    }

    private func trackMouse() {
        guard let screen = NSScreen.screens.first else { return }
        let p = NSEvent.mouseLocation
        let nearX = abs(p.x - screen.frame.midX) < contentSize.width / 2 + 60
        if !revealed, p.y <= screen.frame.minY + 2, nearX {
            setRevealed(true)
        } else if revealed, !pinnedOpen, p.y > screen.frame.minY + contentSize.height + 12 || !nearX {
            setRevealed(false)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = DockPanel(contentRect: NSRect(origin: .zero, size: contentSize),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        // .fullScreenAuxiliary lets it appear over full-screen apps (revealed from the bottom edge).
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true

        let host = NSHostingView(rootView: DockView { [weak self] size in
            self?.contentSize = size
            self?.position(animated: false)
            self?.onLayoutChange()
        }.injecting(state))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func position(animated: Bool) {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let shape = state.styles.active.dockShape
        let y = revealed ? screen.frame.minY + bottomInset(shape) : screen.frame.minY - contentSize.height + 3
        // Round the size *down*: the SwiftUI content won't let the window grow past
        // its fractional size, and AppKit then shrinks it from the bottom, lifting the
        // Dock a point off the screen edge.
        let size = CGSize(width: floor(contentSize.width), height: floor(contentSize.height))
        let frame = NSRect(x: round(screen.frame.midX - size.width / 2), y: round(y),
                           width: size.width, height: size.height)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            // A slide still running would carry on to its old place and win over this one.
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                panel.animator().setFrame(frame, display: true)
            }
            panel.setFrame(frame, display: true)
        }
        if !animated, panel.frame.minY != frame.minY {   // never leave a gap under the Dock
            panel.setFrameOrigin(NSPoint(x: frame.minX, y: frame.minY))
        }
    }
}

/// Is the main display showing a full-screen space?
@MainActor
enum FullScreenDetector {
    /// An invisible window that joins every Space except full-screen ones (no
    /// .fullScreenAuxiliary). When the main display shows a full-screen app the
    /// probe isn't on the active Space. Needs no permission.
    private static let probe: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = .normal - 1
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        return window
    }()

    static func frontAppIsFullScreen() -> Bool {
        guard let main = NSScreen.screens.first else { return false }
        if probe.screen != main || !probe.isVisible {
            probe.setFrameOrigin(NSPoint(x: main.frame.minX, y: main.frame.minY))
            probe.orderFrontRegardless()
        }
        // The probe is the only reliable signal for a full-screen Space. Asking the
        // front app's window misleads: an app can stay frontmost in its full-screen
        // Space while the user has swiped back to the desktop.
        if !probe.isOnActiveSpace { return true }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        // Otherwise: a normal-layer window on this Space covering the whole display.
        // (Only trusted when the menu bar isn't auto-hidden; otherwise a filled window looks the same.)
        guard SystemPrefs.menuBarHiddenValue() != true,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let size = main.frame.size
        return list.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return false }
            return bounds.minX == 0 && bounds.minY == 0 && bounds.width == size.width && bounds.height == size.height
        }
    }
}

private final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Dock view

struct DockView: View {
    let onSize: (CGSize) -> Void

    @EnvironmentObject private var dock: DockModel
    @EnvironmentObject private var styles: StyleStore

    var body: some View {
        let style = styles.active
        Group {
            // The pencil: a circle of its own, right beside the bar, in every shape.
            HStack(alignment: .center, spacing: 10) {
                switch style.dockShape {
                case .edge, .autoHide: EdgeBar(style: style)
                case .taskbar: TaskbarBar(style: style)
                case .floating: FloatingBar(style: style)
                }
                PencilCircle(style: style, diameter: style.dockShape == .taskbar ? 42 : 48)
            }
        }
        .padding(.top, DockLayout.headroom(style.dockShape, iconSize: dock.iconSize, magnify: dock.magnify))
        .fixedSize()
        .fontDesign(style.font.design)
        .tint(style.accent)
        .environment(\.colorScheme, LookTokens(style: style).scheme)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { onSize(geo.size) }
                .onChange(of: geo.size) { _, size in onSize(size) }
        })
        .animation(.easeInOut(duration: 0.3), value: style.id)
    }

}

enum DockLayout {
    /// Transparent space above the bar for magnified icons and name labels.
    static func headroom(_ shape: DockShape, iconSize: Double, magnify: Bool) -> CGFloat {
        switch shape {
        case .taskbar: 30
        case .edge, .autoHide: (magnify ? edgeIcon(iconSize) * 0.4 : 0) + 30
        case .floating: (magnify ? iconSize * 0.45 : 0) + 30
        }
    }

    /// Edge bars use the full icon size.
    static func edgeIcon(_ iconSize: Double) -> CGFloat { CGFloat(iconSize).rounded() }
}

/// The Dock that grows out of the bottom edge of the screen: flush with the
/// edge, rounded on top, with flared corners where it meets the edge.
///
///  [⌕] | Finder · this Style's apps · Styles · All Apps | other open apps (smaller) | [🔋 23:40]
private struct EdgeBar: View {
    let style: Style
    @EnvironmentObject private var dock: DockModel

    var body: some View {
        let icon = DockLayout.edgeIcon(dock.iconSize)
        let others = dock.runningItems
        let shape = EdgeBubble(radius: 22, flare: EdgeBubble.flareSize)
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                SearchButton(size: icon, magnify: dock.magnify)
                DockSeparator(height: icon)
                ForEach(dock.pinnedItems) { DockIcon(item: $0, size: icon, magnify: dock.magnify) }
                DockSeparator(height: icon)
                StylesButton(size: icon, magnify: dock.magnify)
                DrawerButton(size: icon, magnify: dock.magnify)
            }

            if !others.isEmpty {
                OtherAppsGroup(items: others, size: (icon * 0.72).rounded(), magnify: dock.magnify)
                    .padding(.leading, 14)
            }

            TaskbarTray()
                .padding(.leading, 18)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 5)
        .padding(.horizontal, EdgeBubble.flareSize)
        .background(DockSurface(style: style, shape: shape))
        .dropDestination(for: URL.self) { urls, _ in
            dock.drop(urls, on: nil)
            return true
        }
    }
}

/// Open apps that aren't part of this Style: smaller, in their own tray, so
/// the Style's apps stay the focus. Past `limit`, the rest go in a "+N" menu.
private struct OtherAppsGroup: View {
    let items: [DockItem]
    let size: CGFloat
    let magnify: Bool
    static let limit = 6
    @EnvironmentObject private var dock: DockModel

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(items.prefix(Self.limit)) { DockIcon(item: $0, size: size, magnify: magnify) }
            if items.count > Self.limit {
                Menu {
                    ForEach(items.dropFirst(Self.limit)) { item in
                        Button { dock.open(item.path) } label: {
                            Label { Text(item.name) } icon: { Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)) }
                        }
                    }
                } label: {
                    Text("+\(items.count - Self.limit)").font(.caption.weight(.semibold))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(height: size)
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help("Open apps that aren't in this Style")
    }
}

/// Opens the command bar.
private struct SearchButton: View {
    let size: CGFloat
    let magnify: Bool
    @EnvironmentObject private var state: AppState

    var body: some View {
        DockActionButton(symbol: "magnifyingglass", colors: [Color(white: 0.55), Color(white: 0.35)],
                         size: size, magnify: magnify,
                         help: "Search apps, files and the web (\(HotKeyChoice.current.label))") { state.openCommandBar() }
    }
}

/// A bar rising from the bottom edge: rounded top corners, and concave flares
/// where it meets the edge so it reads as part of the screen, not a floating pill.
struct EdgeBubble: InsettableShape {
    var radius: CGFloat
    var flare: CGFloat
    var inset: CGFloat = 0
    static let flareSize: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: 0)
        let top = r.minY + inset, bottom = r.maxY
        let left = r.minX + flare, right = r.maxX - flare
        let radius = min(self.radius, (bottom - top) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: bottom))
        p.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: top), radius: flare)
        p.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: right, y: top), radius: radius)
        p.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: bottom), radius: radius)
        p.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: r.maxX, y: bottom), radius: flare)
        p.addLine(to: CGPoint(x: r.maxX, y: bottom))
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> EdgeBubble {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// The classic pill: pinned apps | running apps | Styles + All Apps.
private struct FloatingBar: View {
    let style: Style
    @EnvironmentObject private var dock: DockModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(dock.pinnedItems) { DockIcon(item: $0, size: dock.iconSize, magnify: dock.magnify) }
            if !dock.runningItems.isEmpty {
                DockSeparator(height: dock.iconSize)
                ForEach(dock.runningItems) { DockIcon(item: $0, size: dock.iconSize, magnify: dock.magnify) }
            }
            DockSeparator(height: dock.iconSize)
            StylesButton(size: dock.iconSize, magnify: dock.magnify)
            DrawerButton(size: dock.iconSize, magnify: dock.magnify)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 3)
        .background(DockSurface(style: style, shape: shape))
        .dropDestination(for: URL.self) { urls, _ in
            dock.drop(urls, on: nil)
            return true
        }
    }
}

/// The taskbar from the Minimal look: weather on the left, apps in the middle,
/// status and clock on the right.
private struct TaskbarBar: View {
    let style: Style
    @EnvironmentObject private var dock: DockModel
    @EnvironmentObject private var home: HomeStore

    private let icon: CGFloat = 30

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 0) {
            TaskbarWeather(setting: home.weatherSetting)
                .frame(width: 150, alignment: .leading)
            Spacer(minLength: 24)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(dock.pinnedItems) { DockIcon(item: $0, size: icon, magnify: false) }
                ForEach(dock.runningItems) { DockIcon(item: $0, size: icon, magnify: false) }
                StylesButton(size: icon, magnify: false)
                DrawerButton(size: icon, magnify: false)
            }
            Spacer(minLength: 24)
            TaskbarTray()
                .frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minWidth: 720)
        .background(DockSurface(style: style, shape: shape))
        .dropDestination(for: URL.self) { urls, _ in
            dock.drop(urls, on: nil)
            return true
        }
    }
}

private struct TaskbarWeather: View {
    let setting: (source: WeatherSource, fahrenheit: Bool)
    @StateObject private var loader = WeatherLoader()

    var body: some View {
        HStack(spacing: 8) {
            if case .loaded(let r) = loader.phase {
                let now = WeatherCode.describe(r.code, isDay: r.isDay)
                Image(systemName: now.symbol).symbolRenderingMode(.multicolor)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(r.temperature.rounded()))°").font(.caption.weight(.semibold))
                    Text(now.text).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "cloud.sun").foregroundStyle(.secondary)
            }
        }
        .task(id: "\(setting.source.key)|\(setting.fahrenheit)") {
            while !Task.isCancelled {
                await loader.load(setting.source, fahrenheit: setting.fahrenheit)
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }
}

private struct TaskbarTray: View {
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        HStack(spacing: 10) {
            if let battery = monitor.snapshot.battery {
                Image(systemName: battery.charging ? "battery.100.bolt" : batterySymbol(battery.percent))
                    .help("\(battery.percent)% · \(battery.line)")
            }
            TimelineView(.everyMinute) { context in
                VStack(alignment: .trailing, spacing: 0) {
                    Text(context.date, format: .dateTime.hour().minute()).font(.caption.weight(.semibold))
                    Text(context.date, format: .dateTime.day().month(.abbreviated)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<13: "battery.0"
        case ..<38: "battery.25"
        case ..<63: "battery.50"
        case ..<88: "battery.75"
        default: "battery.100"
        }
    }
}

/// Bar background in the style's look (blurs what's behind the Dock window).
struct DockSurface<S: InsettableShape>: View {
    let style: Style
    let shape: S

    var body: some View {
        ZStack {
            VisualEffect(material: LookTokens(style: style).isLightSurface ? .popover : .hudWindow).clipShape(shape)
            LookSurface(look: style.look == .glass ? .glass : style.look, accent: style.accent, shape: shape)
                .opacity(style.look == .glass ? 0 : 0.7)
            LookBorder(look: style.look, accent: style.accent, shape: shape)
        }
        .shadow(color: style.look == .neon ? style.accent.opacity(0.45) : .clear, radius: 10)
    }
}

private struct DockIcon: View {
    let item: DockItem
    let size: CGFloat
    let magnify: Bool
    @EnvironmentObject private var dock: DockModel
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    private var scale: CGFloat { magnify && hovering ? 1.4 : 1 }
    private var blocked: Bool { state.focusGuard.isBlocked(bundleID: Bundle(path: item.path)?.bundleIdentifier) }

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .saturation(blocked ? 0 : 1)
                .opacity(blocked ? 0.45 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if blocked {
                        Image(systemName: "moon.fill").font(.system(size: size * 0.28))
                            .foregroundStyle(.white).padding(2).background(.purple, in: Circle())
                    }
                }
                .scaleEffect(scale, anchor: .bottom)
                .overlay(alignment: .top) {
                    if hovering {
                        Text(blocked ? "\(item.name) — paused in this style" : item.name)
                            .font(.callout)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(VisualEffect(material: .toolTip).clipShape(Capsule()))
                            .fixedSize()
                            .offset(y: -size * (scale - 1) - 28)
                    }
                }
            Circle()
                .fill(.primary)
                .frame(width: 4, height: 4)
                .opacity(item.isRunning ? 0.8 : 0)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: hovering)
        .zIndex(hovering ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { dock.open(item.path) }
        .draggable(item.url)
        .dropDestination(for: URL.self) { urls, _ in
            dock.drop(urls, on: item.path)
            return true
        }
        .contextMenu {
            if item.path != DockOrdering.finderPath {
                if dock.isPinned(item.path) {
                    Button("Remove from Dock") { dock.unpin(item.path) }
                } else {
                    Button("Keep in Dock") { dock.pin(item.path) }
                }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            if item.isRunning {
                Divider()
                Button("Hide") { dock.hide(item.path) }
                if item.path != DockOrdering.finderPath {
                    Button("Quit") { dock.quit(item.path) }
                }
            }
        }
    }
}

/// Round button in the Dock, used for Styles and All Apps.
private struct DockActionButton: View {
    let symbol: String
    let colors: [Color]
    let size: CGFloat
    let magnify: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .overlay(Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size * 0.86, height: size * 0.86)
                .frame(width: size, height: size)
                .scaleEffect(magnify && hovering ? 1.4 : 1, anchor: .bottom)
            Color.clear.frame(width: 4, height: 4)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .help(help)
    }
}

private struct StylesButton: View {
    let size: CGFloat
    let magnify: Bool
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var styles: StyleStore

    var body: some View {
        DockActionButton(symbol: styles.active.symbol, colors: [styles.active.accent.opacity(0.9), .orange],
                         size: size, magnify: magnify, help: "Styles") { state.openStylePicker() }
    }
}

/// Edit Style: opens Settings straight on the current style's editor.
private struct PencilButton: View {
    let size: CGFloat
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    var body: some View {
        Image(systemName: "pencil")
            .font(.system(size: size * 0.62, weight: .semibold))
            .foregroundStyle(.primary.opacity(hovering ? 1 : 0.8))
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { state.openStyleEditor() }
            .help("Edit Style")
    }
}

/// The floating Dock's pencil: a circle of its own, in the Dock's material, beside the bar.
private struct PencilCircle: View {
    let style: Style
    let diameter: CGFloat

    var body: some View {
        PencilButton(size: diameter * 0.5)
            .frame(width: diameter, height: diameter)
            .background(DockSurface(style: style, shape: Circle()))
    }
}

private struct DrawerButton: View {
    let size: CGFloat
    let magnify: Bool
    @EnvironmentObject private var state: AppState

    var body: some View {
        DockActionButton(symbol: "square.grid.3x3.fill", colors: [.indigo, .purple],
                         size: size, magnify: magnify, help: "All Apps") { state.openDrawer() }
    }
}

private struct DockSeparator: View {
    let height: CGFloat
    var body: some View {
        Rectangle().fill(.secondary.opacity(0.4))
            .frame(width: 1, height: height * 0.8)
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
    }
}

/// AppKit vibrancy that blurs what's *behind* the window (SwiftUI materials can't).
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
