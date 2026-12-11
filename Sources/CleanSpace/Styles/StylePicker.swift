import SwiftUI

/// The strip of style cards that pops up above the Dock.
/// Click a card, press its number, or use ← → and Return. Esc or clicking away closes it.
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
        let host = NSHostingView(rootView: StylePickerStrip(
            choose: { [weak self] id in
                // Switch first: a style already previewed is on screen, so it lands without a second animation.
                self?.state.applyStyle(id)
                self?.hide()
            },
            edit: { [weak self] in
                self?.hide()
                self?.state.openSettings()
            },
            close: { [weak self] in self?.hide() }
        ).injecting(state))
        host.sizingOptions = []
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        if let screen = NSScreen.screens.first {
            // Above the Dock, but always whole on screen: the Dock's top can be
            // stale (mid-animation, hidden, not measured yet).
            let anchor = anchorY()
            let y = min(max(anchor + 10, screen.frame.minY + 12), screen.frame.maxY - size.height - 12)
            let frame = NSRect(x: screen.frame.midX - size.width / 2, y: y,
                               width: size.width, height: size.height).integral
            Log.style.notice("picker: anchor \(Int(anchor)) size \(Int(size.width))x\(Int(size.height)) at y \(Int(frame.minY)) on \(Int(screen.frame.height))")
            panel.setFrame(frame, display: false)
        }
        onVisibilityChange(true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        state.styles.preview(nil)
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

struct StylePickerStrip: View {
    let choose: (String) -> Void
    let edit: () -> Void
    let close: () -> Void

    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var home: HomeStore
    @State private var highlighted: Int = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(styles.styles.enumerated()), id: \.element.id) { index, style in
                StyleCard(style: style, layout: home.layout(for: style.id), screen: home.previewScreen,
                          isActive: style.id == styles.activeID,
                          isHighlighted: index == highlighted,
                          number: index < 9 ? index + 1 : nil)
                    .onTapGesture { choose(style.id) }
                    .onHover { if $0 { highlighted = index } }
            }
            Button(action: edit) {
                VStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3").font(.title2)
                    Text("Edit").font(.caption)
                }
                .frame(width: 70, height: 118)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(VisualEffect(material: .hudWindow).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            highlighted = styles.styles.firstIndex { $0.id == styles.activeID } ?? 0
            focused = true
        }
        // Live preview: once the highlight rests on a style, the desktop behind shows it.
        .task(id: highlighted) {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, styles.styles.indices.contains(highlighted) else { return }
            styles.preview(styles.styles[highlighted].id)
        }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.return) { choose(styles.styles[highlighted].id); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(characters: .decimalDigits) { press in
            guard let n = Int(press.characters), n >= 1, n <= styles.styles.count else { return .ignored }
            choose(styles.styles[n - 1].id)
            return .handled
        }
    }

    private func move(_ delta: Int) {
        let count = styles.styles.count
        highlighted = (highlighted + delta + count) % count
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
