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

    init(state: AppState) {
        self.state = state
        styleObserver = state.styles.$activeID.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateMode() }
        }
    }

    /// Top edge of the Dock bar, so the style picker can sit right above it.
    var barTop: CGFloat {
        guard let screen = NSScreen.screens.first else { return 120 }
        return screen.frame.minY + (revealed ? 4 : 0) + 74
    }

    func show() {
        if panel == nil { panel = makePanel() }
        isVisible = true
        updateMode()
        panel?.orderFrontRegardless()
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

    private func updateMode() {
        guard isVisible else { return }
        if state.styles.active.dockShape == .autoHide {
            startTracking()
            setRevealed(false)
        } else {
            stopTracking()
            setRevealed(true)
        }
    }

    private func setRevealed(_ value: Bool) {
        revealed = value
        position(animated: true)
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
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true

        let host = NSHostingView(rootView: DockView { [weak self] size in
            self?.contentSize = size
            self?.position(animated: false)
        }.injecting(state))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func position(animated: Bool) {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let y = revealed ? screen.frame.minY + 4 : screen.frame.minY - contentSize.height + 3
        let frame = NSRect(x: screen.frame.midX - contentSize.width / 2, y: y,
                           width: contentSize.width, height: contentSize.height).integral
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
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
            if style.dockShape == .taskbar { TaskbarBar(style: style) } else { FloatingBar(style: style) }
        }
        .padding(.top, headroom(style))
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

    /// Transparent space above the bar for magnified icons and name labels.
    private func headroom(_ style: Style) -> CGFloat {
        style.dockShape == .taskbar ? 30 : (dock.magnify ? dock.iconSize * 0.45 : 0) + 30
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
            TaskbarWeather(city: home.weatherCity)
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
    let city: (city: String, fahrenheit: Bool)?
    @StateObject private var loader = WeatherLoader()

    var body: some View {
        HStack(spacing: 8) {
            if case .loaded(let r) = loader.phase {
                Image(systemName: WeatherCode.describe(r.code).symbol).symbolRenderingMode(.multicolor)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(r.temperature.rounded()))°").font(.caption.weight(.semibold))
                    Text(WeatherCode.describe(r.code).text).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "cloud.sun").foregroundStyle(.secondary)
                    .help("Add a Weather widget with a city to see it here")
            }
        }
        .task(id: city.map { "\($0.city)|\($0.fahrenheit)" } ?? "") {
            guard let city else { return }
            while !Task.isCancelled {
                await loader.load(city: city.city, fahrenheit: city.fahrenheit)
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }
}

private struct TaskbarTray: View {
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        HStack(spacing: 10) {
            if let battery = monitor.battery {
                Image(systemName: monitor.charging ? "battery.100.bolt" : batterySymbol(battery))
                    .help("\(battery)%")
            }
            TimelineView(.everyMinute) { context in
                VStack(alignment: .trailing, spacing: 0) {
                    Text(context.date, format: .dateTime.hour().minute()).font(.caption.weight(.semibold))
                    Text(context.date, format: .dateTime.day().month(.abbreviated)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { monitor.start() }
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
private struct DockSurface<S: InsettableShape>: View {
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
