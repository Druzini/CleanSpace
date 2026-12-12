import SwiftUI

/// The list of styles that opens above the Dock's Styles button. Nothing changes until
/// one is picked: click it, press its number, or use ↑ ↓ and Return. Esc or clicking away closes it.
@MainActor
final class StylePickerController {
    private let state: AppState
    private var panel: PickerPanel?
    private var resignObserver: NSObjectProtocol?
    var anchorY: () -> CGFloat = { 120 }
    var onVisibilityChange: (Bool) -> Void = { _ in }

    init(state: AppState) {
        self.state = state
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let (host, size) = Self.measured(StyleList(
            choose: { [weak self] id in
                self?.hide()
                self?.state.applyStyle(id)
            },
            edit: { [weak self] in
                self?.hide()
                self?.state.openStyleEditor()
            },
            close: { [weak self] in self?.hide() }
        ).injecting(state))
        panel.contentView = host
        if let screen = NSScreen.screens.first {
            let anchor = anchorY()
            let frame = Self.frame(size: size, anchor: anchor, mouse: NSEvent.mouseLocation, screen: screen.frame)
            Log.style.notice("picker: anchor \(Int(anchor)) size \(Int(size.width))x\(Int(size.height)) at y \(Int(frame.minY)) on \(Int(screen.frame.height))")
            panel.setFrame(frame, display: false)
        }
        onVisibilityChange(true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    /// The view in a host, and the size it wants. Measured before the host stops sizing
    /// itself: after that it answers 0×0.
    static func measured<V: View>(_ view: V) -> (NSView, CGSize) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.sizingOptions = []
        return (host, size)
    }

    /// Right above the Dock and always whole on screen (the Dock's top can be stale), over
    /// the button that was clicked; in the middle when opened another way.
    static func frame(size: CGSize, anchor: CGFloat, mouse: CGPoint, screen: CGRect) -> CGRect {
        let y = min(max(anchor + 10, screen.minY + 12), screen.maxY - size.height - 12)
        let center = screen.contains(mouse) && mouse.y <= anchor ? mouse.x : screen.midX
        let x = min(max(center - size.width / 2, screen.minX + 12), screen.maxX - size.width - 12)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        onVisibilityChange(false)
    }

    private func makePanel() -> PickerPanel {
        let panel = PickerPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.onCancel = { [weak self] in self?.hide() }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.hide() } }
        return panel
    }
}

private final class PickerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

struct StyleList: View {
    let choose: (String) -> Void
    let edit: () -> Void
    let close: () -> Void

    @EnvironmentObject private var styles: StyleStore
    @State private var highlighted: Int?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(styles.styles.enumerated()), id: \.element.id) { index, style in
                Button { choose(style.id) } label: { row(style, index: index) }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { highlighted = index } else if highlighted == index { highlighted = nil }
                    }
            }
            Divider().padding(.horizontal, 8).padding(.vertical, 4)
            Button(action: edit) {
                Label("Edit \(styles.active.name)…", systemImage: "slider.horizontal.3")
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(width: 250)
        .background(VisualEffect(material: .hudWindow).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.return) {
            if let highlighted, styles.styles.indices.contains(highlighted) { choose(styles.styles[highlighted].id) }
            return .handled
        }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(characters: .decimalDigits) { press in
            guard let n = Int(press.characters), n >= 1, n <= styles.styles.count else { return .ignored }
            choose(styles.styles[n - 1].id)
            return .handled
        }
    }

    private func row(_ style: Style, index: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: style.symbol)
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(style.seed))
            Text(style.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            if style.id == styles.activeID {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(.white.opacity(highlighted == index ? 0.14 : 0)))
        .contentShape(Rectangle())
    }

    private func move(_ delta: Int) {
        let count = styles.styles.count
        let from = highlighted ?? styles.styles.firstIndex { $0.id == styles.activeID } ?? 0
        highlighted = (from + delta + count) % count
    }
}

/// A miniature, faithful preview of a style: its wallpaper, its widget layout
/// and its Dock shape.
struct StyleCard: View {
    let style: Style
    let layout: [WidgetInstance]
    let screen: CGSize
    let isActive: Bool
    let isHighlighted: Bool
    let number: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StylePreview(style: style, layout: layout, screen: screen)
                .frame(width: 176, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isActive ? style.accent : (isHighlighted ? .white.opacity(0.6) : .white.opacity(0.12)),
                                  lineWidth: isActive || isHighlighted ? 2.5 : 1))
                .scaleEffect(isHighlighted ? 1.04 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.75), value: isHighlighted)
            HStack(spacing: 6) {
                Image(systemName: style.symbol)
                Text(style.name).font(.callout.weight(.semibold))
                Spacer()
                if let number { Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .frame(width: 176)
        }
        .contentShape(Rectangle())
    }
}

struct StylePreview: View {
    let style: Style
    let layout: [WidgetInstance]
    /// The real screen size, so the preview uses the exact same geometry.
    let screen: CGSize

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let scale = w / max(screen.width, 1)
            let metrics = HomeGridMetrics(size: screen, style: style)
            ZStack(alignment: .topLeading) {
                WallpaperView(style: style).frame(width: w, height: h)
                if style.headline != .none {
                    Text(style.headline == .weekday
                         ? Date.now.formatted(.dateTime.weekday(.wide)).uppercased()
                         : ClockWidget.greeting(hour: Calendar.current.component(.hour, from: .now)))
                        .font(.system(size: (style.headline == .weekday ? 78 : 54) * scale, weight: .light))
                        .tracking(style.headline == .weekday ? 34 * scale : 0)
                        .foregroundStyle(LookTokens(style: style).headline)
                        .frame(width: w).offset(y: metrics.headlineTop * scale)
                }
                ForEach(layout) { widget in
                    let f = metrics.frame(widget.rect)
                    let rect = CGRect(x: f.minX * scale, y: f.minY * scale, width: f.width * scale, height: f.height * scale)
                    let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
                    ZStack {
                        LookSurface(look: style.look, accent: style.accent, shape: shape)
                        LookBorder(look: style.look, accent: style.accent, shape: shape)
                    }
                    .environment(\.colorScheme, LookTokens(style: style).scheme)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                }
                // Dock silhouette
                let edge = style.dockShape.isEdge
                let dockW = style.dockShape == .taskbar || edge ? w * 0.6 : w * 0.42
                let dockH = h * 0.07
                Group {
                    if edge {
                        EdgeBubble(radius: 3, flare: 2)
                            .fill(style.look == .light ? Color.white.opacity(0.8) : Color.black.opacity(0.45))
                    } else {
                        Capsule()
                            .fill(style.look == .light ? Color.white.opacity(0.8) : Color.black.opacity(0.45))
                            .overlay(Capsule().strokeBorder(style.look == .neon ? style.accent : .white.opacity(0.3), lineWidth: 0.6))
                    }
                }
                .frame(width: dockW, height: dockH)
                .offset(x: (w - dockW) / 2, y: style.dockShape == .autoHide ? h - dockH * 0.3 : (edge ? h - dockH : h * 0.9))
            }
        }
    }
}
