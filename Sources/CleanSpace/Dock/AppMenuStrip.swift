import AppKit
import ApplicationServices
import SwiftUI
import Combine

// The front app's menus (File, Edit, View…) in the free strip beside the Dock.
// Windows already stop above the Dock, so the strip to its right is empty space;
// the menus open *inside* that strip (drilling down, like a breadcrumb) and never
// cover anything else. Reading and pressing menu items needs Accessibility.

/// One entry of an app menu, read through Accessibility.
struct AppMenuItem: Identifiable {
    let id: Int
    let title: String
    var shortcut: String? = nil
    var enabled = true
    var hasSubmenu = false
    var isChecked = false
    /// nil in previews and snapshots.
    var element: AXUIElement? = nil
}

enum AppMenuReader {
    /// The menu bar's top-level titles, without the Apple menu.
    static func topLevel(pid: pid_t) -> [AppMenuItem] {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = value(app, kAXMenuBarAttribute) else { return [] }
        let items = children(bar as! AXUIElement)
        return items.enumerated().dropFirst().compactMap { index, element in
            guard let title = value(element, kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
            let enabled = (value(element, kAXEnabledAttribute) as? Bool) ?? true
            return AppMenuItem(id: index, title: title, enabled: enabled, hasSubmenu: true, element: element)
        }
    }

    /// The items of a menu bar title or a submenu item. Separators are dropped.
    static func items(of parent: AXUIElement) -> [AppMenuItem] {
        guard let menu = children(parent).first(where: { role($0) == kAXMenuRole }) else { return [] }
        return children(menu).enumerated().compactMap { index, element in
            guard role(element) == kAXMenuItemRole,
                  let title = value(element, kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
            let submenu = children(element).contains { role($0) == kAXMenuRole }
            let mark = value(element, "AXMenuItemMarkChar") as? String
            return AppMenuItem(
                id: index, title: title,
                shortcut: submenu ? nil : shortcut(char: value(element, "AXMenuItemCmdChar") as? String,
                                                   modifiers: (value(element, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue),
                enabled: (value(element, kAXEnabledAttribute) as? Bool) ?? true,
                hasSubmenu: submenu, isChecked: !(mark ?? "").isEmpty, element: element)
        }
    }

    @discardableResult
    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// "⇧⌘S" from Accessibility's command character and modifier bits
    /// (1 shift, 2 option, 4 control, 8 = no command key).
    static func shortcut(char: String?, modifiers: Int?) -> String? {
        guard let char, let scalar = char.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F else { return nil }
        let m = modifiers ?? 0
        var s = ""
        if m & 4 != 0 { s += "⌃" }
        if m & 2 != 0 { s += "⌥" }
        if m & 1 != 0 { s += "⇧" }
        if m & 8 == 0 { s += "⌘" }
        return s + (char == " " ? "Space" : char.uppercased())
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func role(_ element: AXUIElement) -> String? {
        value(element, kAXRoleAttribute) as? String
    }
}

@MainActor
final class AppMenuModel: ObservableObject {
    @Published private(set) var appName = ""
    @Published private(set) var appIcon: NSImage?
    @Published private(set) var topLevel: [AppMenuItem] = []
    /// The menus opened so far ("File" ▸ "Open Recent"); empty shows the top level.
    @Published private(set) var path: [AppMenuItem] = []
    @Published private(set) var items: [AppMenuItem] = []
    private var pid: pid_t = 0

    var current: [AppMenuItem] { path.isEmpty ? topLevel : items }

    /// Previews and snapshots: fixed contents, no app behind them.
    init(preview app: String = "", icon: NSImage? = nil, topLevel: [AppMenuItem] = [], path: [AppMenuItem] = [], items: [AppMenuItem] = []) {
        appName = app
        appIcon = icon
        self.topLevel = topLevel
        self.path = path
        self.items = items
    }

    func load(_ app: NSRunningApplication?) {
        guard let app, AXIsProcessTrusted() else { clear(); return }
        if app.processIdentifier != pid { path = []; items = [] }
        pid = app.processIdentifier
        appName = app.localizedName ?? ""
        appIcon = app.icon
        topLevel = AppMenuReader.topLevel(pid: pid)
    }

    func reload() {
        guard pid != 0, let app = NSRunningApplication(processIdentifier: pid) else { return }
        load(app)
    }

    func clear() {
        pid = 0
        appName = ""
        appIcon = nil
        topLevel = []
        path = []
        items = []
    }

    func select(_ item: AppMenuItem) {
        guard item.enabled, let element = item.element else { return }
        if item.hasSubmenu {
            let children = AppMenuReader.items(of: element)
            guard !children.isEmpty else { return }
            path.append(item)
            items = children
        } else {
            AppMenuReader.press(element)
            backToTop()
        }
    }

    func back() {
        guard !path.isEmpty else { return }
        path.removeLast()
        if let parent = path.last?.element { items = AppMenuReader.items(of: parent) } else { items = [] }
    }

    func backToTop() {
        path = []
        items = []
    }
}

/// The strip's contents: app icon (or a back button) and the current menu as chips.
struct AppMenuStripView: View {
    @ObservedObject var model: AppMenuModel
    let style: Style
    let height: CGFloat

    @State private var leaveTask: Task<Void, Never>?

    private static let chipHeight: CGFloat = 28
    private static let gap: CGFloat = 6

    /// Items wrap into as many rows as the strip's height allows.
    private var rows: Int {
        guard !model.path.isEmpty else { return 1 }
        return max(1, Int((height - 16 + Self.gap) / (Self.chipHeight + Self.gap)))
    }

    var body: some View {
        let shape = EdgeBubble(radius: 18, flare: EdgeBubble.flareSize)
        HStack(spacing: 10) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(Self.chipHeight), spacing: Self.gap), count: rows),
                          spacing: Self.gap) {
                    ForEach(model.current) { item in
                        MenuChip(item: item, prominent: model.path.isEmpty) { model.select(item) }
                    }
                }
                .padding(.vertical, 2)
            }
            .id(model.path.map(\.id))   // start each menu scrolled to its beginning
        }
        .padding(.leading, 14 + EdgeBubble.flareSize)
        .padding(.trailing, 8 + EdgeBubble.flareSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(DockSurface(style: style, shape: shape))
        .contentShape(shape)
        .fontDesign(style.font.design)
        .tint(style.accent)
        .environment(\.colorScheme, LookTokens(style: style).scheme)
        .animation(.easeOut(duration: 0.15), value: model.path.map(\.id))
        .onHover { inside in
            leaveTask?.cancel()
            if inside {
                if model.path.isEmpty { model.reload() }   // menus change as the app's state changes
            } else if !model.path.isEmpty {
                // Wander off for a while and the strip folds back to the menu titles.
                leaveTask = Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    model.backToTop()
                }
            }
        }
    }

    @ViewBuilder private var header: some View {
        if let open = model.path.last {
            Button(action: model.back) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    Text(open.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 10)
                .frame(height: Self.chipHeight)
                .background(Capsule().fill(.tint.opacity(0.22)))
            }
            .buttonStyle(.plain)
            .help("Back")
            .fixedSize()
        } else if let icon = model.appIcon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 26, height: 26)
                .help(model.appName)
        }
    }
}

private struct MenuChip: View {
    let item: AppMenuItem
    let prominent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if item.isChecked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                Text(item.title)
                    .font(.system(size: 13, weight: prominent ? .medium : .regular))
                    .lineLimit(1)
                if let shortcut = item.shortcut {
                    Text(shortcut).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if item.hasSubmenu && !prominent {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(hovering && item.enabled ? 0.16 : 0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }
}

/// Places the strip in the free space right of the Dock, at exactly the height
/// windows leave clear, and keeps it on the front app's menus.
@MainActor
final class AppMenuStripController {
    private let state: AppState
    private let dock: DockController
    private let model = AppMenuModel()
    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []
    private var settings: AnyCancellable?
    private var style: AnyCancellable?
    private var trustTimer: Timer?
    private var trusted = AXIsProcessTrusted()
    private var showingPermission: Bool?

    /// Narrower than this and the strip isn't worth showing.
    nonisolated static let minimumWidth: CGFloat = 220

    init(state: AppState, dock: DockController) {
        self.state = state
        self.dock = dock
        settings = state.dock.$showsAppMenu.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.layout() }
        }
        style = state.styles.$activeID.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.rebuild() }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.frontAppChanged(app) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        // macOS doesn't announce an Accessibility grant, so look every 2 seconds;
        // the menus appear as soon as it's allowed, no relaunch.
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTrust() }
        }
        frontAppChanged(NSWorkspace.shared.frontmostApplication)
    }

    private func checkTrust() {
        let now = AXIsProcessTrusted()
        guard now != trusted else { return }
        trusted = now
        Log.app.notice("accessibility \(now ? "granted" : "missing", privacy: .public)")
        frontAppChanged(NSWorkspace.shared.frontmostApplication)
    }

    /// Where the strip goes, or nil when there's no room for it. Pure; screen coordinates (bottom-left origin).
    nonisolated static func frame(screen: CGRect, dockFrame: CGRect, reserved: CGFloat) -> CGRect? {
        let minX = dockFrame.maxX + 6, maxX = screen.maxX - 6
        guard reserved >= 44, maxX - minX >= minimumWidth else { return nil }
        return CGRect(x: minX, y: screen.minY, width: maxX - minX, height: reserved).integral
    }

    private func frontAppChanged(_ app: NSRunningApplication?) {
        // CleanSpace itself (its desktop layer, Settings) has no menus worth mirroring.
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            model.load(app)
            if model.topLevel.isEmpty {   // a launching app builds its menus a moment later
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, NSWorkspace.shared.frontmostApplication == app else { return }
                    self.model.load(app)
                    self.layout()
                }
            }
        } else {
            model.clear()
        }
        layout()
    }

    /// Called when the Dock moves, resizes, hides or goes full screen.
    func layout() {
        let needsPermission = !AXIsProcessTrusted()
        guard state.dock.showsAppMenu, needsPermission || !model.topLevel.isEmpty,
              let reserved = dock.reservedHeight, let dockFrame = dock.barFrame,
              let screen = NSScreen.screens.first,
              let frame = Self.frame(screen: screen.frame, dockFrame: dockFrame, reserved: reserved) else {
            panel?.orderOut(nil)
            return
        }
        if panel == nil { panel = makePanel() }
        guard let panel else { return }
        if panel.frame != frame || panel.contentView == nil || showingPermission != needsPermission {
            showingPermission = needsPermission
            rebuild(height: frame.height)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private func rebuild(height: CGFloat? = nil) {
        guard let panel else { return }
        let style = state.styles.active
        let height = height ?? panel.frame.height
        let host: NSView = showingPermission == true
            ? NSHostingView(rootView: AccessibilityNeededView(style: style))
            : NSHostingView(rootView: AppMenuStripView(model: model, style: style, height: height))
        (host as? NSHostingView<AccessibilityNeededView>)?.sizingOptions = []
        (host as? NSHostingView<AppMenuStripView>)?.sizingOptions = []
        panel.contentView = host
    }

    private func makePanel() -> NSPanel {
        let panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        // No .fullScreenAuxiliary: in full screen there is no free strip.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

/// Shown in the strip while CleanSpace can't use Accessibility: without it
/// windows slide under the Dock and app menus can't be read.
struct AccessibilityNeededView: View {
    let style: Style

    var body: some View {
        let shape = EdgeBubble(radius: 18, flare: EdgeBubble.flareSize)
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").font(.system(size: 18)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Allow Accessibility").font(.system(size: 13, weight: .semibold))
                Text("Keeps windows above the Dock and shows app menus here.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            Button("Open Settings") { WindowManager.requestAccess() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.leading, 14 + EdgeBubble.flareSize)
        .padding(.trailing, 10 + EdgeBubble.flareSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DockSurface(style: style, shape: shape))
        .fontDesign(style.font.design)
        .tint(style.accent)
        .environment(\.colorScheme, LookTokens(style: style).scheme)
    }
}

private final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
