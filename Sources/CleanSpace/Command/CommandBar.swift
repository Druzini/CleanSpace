import AppKit
import Combine
import SwiftUI

/// The command bar: a centered search panel opened with the global shortcut
/// (⌥Space by default), the Dock's search pill or the menu bar. Type to find
/// apps, switch styles, run CleanSpace actions or search the web.
@MainActor
final class CommandBarController {
    private let state: AppState
    private var panel: CommandPanel?
    private var resignObserver: NSObjectProtocol?
    private let model = CommandBarModel()
    private var heightWatch: AnyCancellable?

    init(state: AppState) {
        self.state = state
        // The panel grows with the results, keeping its top edge in place (like Spotlight).
        heightWatch = model.$sections.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resize(animated: true) }
        }
    }

    /// Top edge of the panel: about a quarter of the way down the screen.
    private var topY: CGFloat {
        guard let screen = NSScreen.screens.first else { return 600 }
        return screen.frame.maxY - screen.frame.height * 0.24
    }

    private func resize(animated: Bool) {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let height = model.preferredHeight
        let frame = CGRect(x: screen.frame.midX - CommandBarView.width / 2, y: topY - height,
                           width: CommandBarView.width, height: height).integral
        guard frame != panel.frame else { return }
        if animated && panel.isVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: false)
        }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.query = ""
        model.sources = sources()
        model.refresh()
        let host = NSHostingView(rootView: CommandBarView(model: model, run: { [weak self] in self?.run($0) },
                                                          close: { [weak self] in self?.hide() })
            .injecting(state))
        host.sizingOptions = []
        panel.contentView = host
        resize(animated: false)
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        model.files.stop()
        panel.orderOut(nil)
    }

    private func sources() -> CommandSources {
        let style = state.styles.activeID
        let usage = state.dock.usage
        var suggested = usage.top(style: style, limit: 6)
        for path in state.dock.pinnedItems.map(\.path) where suggested.count < 6 && !suggested.contains(path) {
            suggested.append(path)
        }
        return CommandSources(
            apps: state.catalog.apps,
            styles: state.styles.styles,
            activeStyleID: style,
            workspaces: state.workspaces.workspaces.map { ($0.id, $0.name, $0.symbol) },
            usage: { usage.count($0, style: style) },
            suggested: suggested)
    }

    private func run(_ action: CommandAction) {
        hide()
        switch action {
        case .openApp(let path): state.dock.open(path)
        case .applyStyle(let id): state.applyStyle(id)
        case .openURL(let url): NSWorkspace.shared.open(url)
        case .openWorkspace(let id):
            if let ws = state.workspaces.workspaces.first(where: { $0.id == id }) { WorkspaceLauncher.activate(ws) }
        case .builtin(let command):
            switch command {
            case .editHome: state.home.isEditing = true
            case .addWidget: state.home.isEditing = true; state.home.showingGallery = true
            case .allApps: state.openDrawer()
            case .styles: state.openStylePicker()
            case .cleanDesktop: _ = state.cleaner.cleanDesktop()
            case .settings: state.openSettings()
            }
        }
    }

    private func makePanel() -> CommandPanel {
        let panel = CommandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.onCancel = { [weak self] in self?.hide() }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.hide() } }
        return panel
    }
}

private final class CommandPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class CommandBarModel: ObservableObject {
    @Published var query = "" {
        didSet {
            sources.files = []
            refresh()
            files.search(query)
        }
    }
    @Published private(set) var sections: [CommandSection] = []
    @Published var selection = 0
    var sources = CommandSources()
    let files = FileSearcher()

    init() {
        files.onResults = { [weak self] paths in
            guard let self else { return }
            // Keep the highlight only where the user moved it; otherwise the top result wins.
            let selectedID = self.selection == 0 ? nil : self.selected?.id
            self.sources.files = paths
            self.sections = CommandSearch.results(for: self.query, in: self.sources)
            self.selection = selectedID.flatMap { id in self.items.firstIndex { $0.id == id } } ?? 0
        }
    }

    var items: [CommandItem] { sections.flatMap(\.items) }

    func refresh() {
        sections = CommandSearch.results(for: query, in: sources)
        selection = 0
    }

    /// Panel height for the current results: field + rows + footer, capped.
    var preferredHeight: CGFloat {
        let rows = CGFloat(items.count) * CommandBarView.rowHeight
        let headers = CGFloat(sections.count) * CommandBarView.sectionHeaderHeight
        let list = sections.isEmpty ? 0 : min(rows + headers + 16, CommandBarView.maxListHeight)
        return CommandBarView.fieldHeight + list + CommandBarView.footerHeight + 2
    }

    func move(_ delta: Int) {
        let count = items.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    var selected: CommandItem? { items.indices.contains(selection) ? items[selection] : nil }
}

struct CommandBarView: View {
    static let width: CGFloat = 680
    static let fieldHeight: CGFloat = 64
    static let footerHeight: CGFloat = 34
    static let rowHeight: CGFloat = 44
    static let sectionHeaderHeight: CGFloat = 28
    static let maxListHeight: CGFloat = 440

    @ObservedObject var model: CommandBarModel
    let run: (CommandAction) -> Void
    let close: () -> Void
    @EnvironmentObject private var styles: StyleStore
    @FocusState private var focused: Bool

    var body: some View {
        let style = styles.active
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                TextField("Search apps, files, Styles or the web", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular))
                    .focused($focused)
                    .onSubmit { if let item = model.selected { run(item.action) } }
                    .onKeyPress(.upArrow) { model.move(-1); return .handled }
                    .onKeyPress(.downArrow) { model.move(1); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
            }
            .padding(.horizontal, 20)
            .frame(height: Self.fieldHeight)

            Divider().opacity(0.5)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.sections) { section in
                            Text(section.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .frame(height: CommandBarView.sectionHeaderHeight, alignment: .bottomLeading)
                            ForEach(section.items) { item in
                                let index = model.items.firstIndex(of: item) ?? 0
                                CommandRow(item: item, selected: index == model.selection)
                                    .id(item.id)
                                    .onTapGesture { run(item.action) }
                                    .onHover { if $0 { model.selection = index } }
                            }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selection) { _, _ in
                    if let id = model.selected?.id { proxy.scrollTo(id) }
                }
            }

            Divider().opacity(0.5)
            HStack(spacing: 14) {
                Label(style.name, systemImage: style.symbol).foregroundStyle(.secondary)
                Spacer()
                hint("↑↓", "move")
                hint("↩", "open")
                hint("esc", "close")
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .frame(height: Self.footerHeight)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(VisualEffect(material: LookTokens(style: style).isLightSurface ? .popover : .hudWindow))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme, LookTokens(style: style).scheme)
        .tint(style.accent)
        .onAppear { focused = true }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.caption.weight(.semibold))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
            Text(label).foregroundStyle(.secondary)
        }
    }
}

private struct CommandRow: View {
    let item: CommandItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.body).lineLimit(1)
                Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if selected { Image(systemName: "return").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10)
        .frame(height: CommandBarView.rowHeight - 2)
        .background(selected ? Color.accentColor.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch item.icon {
        case .app(let path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
        case .symbol(let name, let hex):
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill((hex.flatMap { Color(hex: $0) } ?? .gray).opacity(0.85))
                .overlay(Image(systemName: name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
        }
    }
}
