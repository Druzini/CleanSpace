import AppKit
import ApplicationServices
import SwiftUI
import Combine

// App menus (File, Edit, View…) in floating trays left and right of the Dock.
// Windows stop above the Dock, so the space beside it is free. Each tray shows
// the menus of the window snapped above it; the menus open *inside* the tray
// (drilling down, like a breadcrumb) and never cover anything else. Reading and
// pressing menu items needs Accessibility.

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
    private(set) var pid: pid_t = 0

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
            // The strip may belong to a window that isn't in front; bring its app
            // forward first so the command acts on that window.
            if let app = NSRunningApplication(processIdentifier: pid), !app.isActive {
                app.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { AppMenuReader.press(element) }
            } else {
                AppMenuReader.press(element)
            }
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

/// Measurements of the floating trays.
enum TrayLook {
    /// Air between a tray and the Dock, and between a tray and the screen's side.
    static let gap: CGFloat = 10
    static let maxHeight: CGFloat = 64
    static let itemWidth: CGFloat = 212
    static let rowHeight: CGFloat = 24
    static let maxRows = 2
}

/// A floating tray in the Dock's own material, as wide as its contents. The window
/// around it is clear and takes the whole free space, so a menu can open wide.
struct MenuTray<Content: View>: View {
    /// The side of the free space the tray hugs: the one by the Dock.
    var hugs: HorizontalAlignment = .leading
    @ViewBuilder var content: Content
    @EnvironmentObject private var styles: StyleStore

    var body: some View {
        let style = styles.active
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
            .background(DockSurface(style: style, shape: shape))
            .clipShape(shape)
            .fontDesign(style.font.design)
            .tint(style.accent)
            .environment(\.colorScheme, LookTokens(style: style).scheme)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: hugs, vertical: .center))
    }
}

/// One tray's contents: the app's menu titles, or an opened menu's items.
struct AppMenuStripView: View {
    @ObservedObject var model: AppMenuModel
    let height: CGFloat
    var hugs: HorizontalAlignment = .leading

    @State private var leaveTask: Task<Void, Never>?

    private var rows: Int {
        min(model.items.count, max(1, min(TrayLook.maxRows, Int((height - 8) / TrayLook.rowHeight))))
    }

    var body: some View {
        MenuTray(hugs: hugs) {
            if model.path.isEmpty { titles } else { opened }
        }
        .animation(.easeOut(duration: 0.16), value: model.path.map(\.id))
        .onHover { inside in
            leaveTask?.cancel()
            if inside {
                if model.path.isEmpty { model.reload() }   // menus change with the app's state
            } else if !model.path.isEmpty {
                // Wander off for a while and the tray folds back to the menu titles.
                leaveTask = Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    model.backToTop()
                }
            }
        }
    }

    /// The app's icon, then its menu titles. Scrolls only when they don't fit.
    private var titles: some View {
        HStack(spacing: 4) {
            if let icon = model.appIcon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 30, height: 30)
                    .padding(.horizontal, 4)
                    .help(model.appName)
            }
            ViewThatFits(in: .horizontal) {
                titleRow
                ScrollView(.horizontal, showsIndicators: false) { titleRow }
            }
        }
    }

    private var titleRow: some View {
        HStack(spacing: 0) {
            ForEach(model.topLevel) { item in
                TrayButton(title: item.title, bold: item.id == model.topLevel.first?.id) { model.select(item) }
                    .disabled(!item.enabled)
            }
        }
    }

    /// An opened menu: the way back, then its items in two rows.
    private var opened: some View {
        let columns = CGFloat((model.items.count + rows - 1) / max(1, rows))
        return HStack(spacing: 8) {
            TrayButton(title: model.path.last?.title ?? "", symbol: "chevron.left", bold: true, filled: true, action: model.back)
                .help(model.path.count > 1 ? "Back to \(model.path[model.path.count - 2].title)" : "Back")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(TrayLook.rowHeight), spacing: 2), count: rows), spacing: 4) {
                    ForEach(model.items) { item in TrayItem(item: item) { model.select(item) } }
                }
            }
            .frame(maxWidth: columns * TrayLook.itemWidth + max(0, columns - 1) * 4)
            .id(model.path.map(\.id))   // each menu starts scrolled to its beginning
        }
    }
}

/// A menu title, or the way back from an opened menu: a soft pill under the pointer.
private struct TrayButton: View {
    let title: String
    var symbol: String? = nil
    var bold = false
    var filled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                Text(title).font(.system(size: 13, weight: bold ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(.primary.opacity(hovering ? 0.16 : filled ? 0.09 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

/// One item of an opened menu: check, title, shortcut or ›.
private struct TrayItem: View {
    let item: AppMenuItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if item.isChecked { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                Text(item.title).font(.system(size: 12.5)).lineLimit(1)
                Spacer(minLength: 8)
                if let shortcut = item.shortcut {
                    Text(shortcut).font(.system(size: 11)).foregroundStyle(.secondary)
                } else if item.hasSubmenu {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: TrayLook.itemWidth, height: TrayLook.rowHeight)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(hovering && item.enabled ? 0.16 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }
}

/// Which app each strip belongs to, from the windows on screen.
enum StripOwners {
    struct Window: Equatable {
        let pid: pid_t
        /// Top-left origin (Core Graphics / Accessibility coordinates).
        let frame: CGRect
    }

    /// The front-most window sitting right above `strip` (both top-left origin):
    /// its bottom edge reaches down to the strip and it covers a good part of it.
    static func owner(of strip: CGRect, windows: [Window]) -> pid_t? {
        windows.first { w in
            let overlap = min(w.frame.maxX, strip.maxX) - max(w.frame.minX, strip.minX)
            return w.frame.maxY >= strip.minY - 60
                && overlap >= min(strip.width, w.frame.width) * 0.5
        }?.pid
    }

    /// Owners for the left and right strips. A window spanning both gets one
    /// strip only (the right), and with no window above either, the front app
    /// takes the right strip.
    static func assign(left: CGRect?, right: CGRect?, windows: [Window], front: pid_t?) -> (left: pid_t?, right: pid_t?) {
        var l = left.flatMap { owner(of: $0, windows: windows) }
        var r = right.flatMap { owner(of: $0, windows: windows) }
        if let lp = l, lp == r {
            if right == nil { r = nil } else { l = nil }
        }
        if l == nil, r == nil {
            if right != nil { r = front } else { l = front }
        }
        return (l, r)
    }

    /// Regular windows on screen, front to back, without CleanSpace's own.
    @MainActor
    static func onScreen() -> [Window] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict),
                  frame.width >= 120, frame.height >= 80 else { return nil }
            return Window(pid: pid, frame: frame)
        }
    }
}

/// Places a floating tray on each side of the Dock, inside the space windows leave
/// clear, each showing the menus of the window snapped above it.
@MainActor
final class AppMenuStripController {
    enum Side { case left, right }

    @MainActor private final class Strip {
        let side: Side
        let model = AppMenuModel()
        var panel: NSPanel?
        var showingPermission: Bool?
        init(side: Side) { self.side = side }
    }

    private let state: AppState
    private let dock: DockController
    private let strips = [Strip(side: .left), Strip(side: .right)]
    private var observers: [NSObjectProtocol] = []
    private var settings: AnyCancellable?
    private var timer: Timer?
    private var trusted = AXIsProcessTrusted()

    /// Narrower than this and a strip isn't worth showing.
    nonisolated static let minimumWidth: CGFloat = 220

    init(state: AppState, dock: DockController) {
        self.state = state
        self.dock = dock
        settings = state.dock.$showsAppMenu.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.layout() }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        // Windows move without telling us, and macOS doesn't announce an
        // Accessibility grant: look once a second (one window-list read).
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        layout()
    }

    private func tick() {
        let now = AXIsProcessTrusted()
        if now != trusted {
            trusted = now
            Log.app.notice("accessibility \(now ? "granted" : "missing", privacy: .public)")
        }
        layout()
    }

    /// The free space a tray floats in, or nil when there's no room. Pure; screen coordinates (bottom-left origin).
    nonisolated static func frame(_ side: Side, screen: CGRect, dockFrame: CGRect, reserved: CGFloat) -> CGRect? {
        let minX = side == .right ? dockFrame.maxX + TrayLook.gap : screen.minX + TrayLook.gap
        let maxX = side == .right ? screen.maxX - TrayLook.gap : dockFrame.minX - TrayLook.gap
        guard reserved >= 52, maxX - minX >= minimumWidth else { return nil }
        // Beside a floating Dock the tray lines up with it; beside an edge Dock it
        // floats just off the screen's bottom.
        let floating = dockFrame.minY > screen.minY
        let bottom = floating ? dockFrame.minY : screen.minY + 6
        let space = dockFrame.maxY - bottom - (floating ? 0 : 4)
        let height = min(space, TrayLook.maxHeight)
        return CGRect(x: minX, y: bottom + (space - height) / 2, width: maxX - minX, height: height).integral
    }

    /// Called when the Dock moves, resizes, hides or goes full screen, and every second.
    func layout() {
        let needsPermission = !AXIsProcessTrusted()
        guard state.dock.showsAppMenu, let reserved = dock.reservedHeight, let dockFrame = dock.barFrame,
              let screen = NSScreen.screens.first?.frame else {
            strips.forEach { $0.panel?.orderOut(nil) }
            return
        }
        let frames = strips.map { Self.frame($0.side, screen: screen, dockFrame: dockFrame, reserved: reserved) }

        var owners: [pid_t?] = [nil, nil]
        if needsPermission {
            owners = [nil, frames[1] != nil ? 0 : nil]   // one strip asks for the permission
            if frames[1] == nil, frames[0] != nil { owners[0] = 0 }
        } else {
            // Strip rects in top-left coordinates, to compare with window frames.
            let flip = { (r: CGRect) in CGRect(x: r.minX, y: screen.maxY - r.maxY, width: r.width, height: r.height) }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let me = ProcessInfo.processInfo.processIdentifier
            let result = StripOwners.assign(left: frames[0].map(flip), right: frames[1].map(flip),
                                            windows: StripOwners.onScreen(), front: front == me ? nil : front)
            owners = [result.left, result.right]
        }

        for (index, strip) in strips.enumerated() {
            guard let visible = frames[index], let owner = owners[index] else {
                strip.panel?.orderOut(nil)
                if !needsPermission { strip.model.clear() }
                continue
            }
            if !needsPermission {
                if strip.model.pid != owner {
                    strip.model.load(NSRunningApplication(processIdentifier: owner))
                }
                guard !strip.model.topLevel.isEmpty else {
                    // A launching app builds its menus a moment later; the next tick retries.
                    strip.model.clear()
                    strip.panel?.orderOut(nil)
                    continue
                }
            }
            if strip.panel == nil { strip.panel = makePanel() }
            guard let panel = strip.panel else { continue }
            let frame = visible
            if panel.frame.size != frame.size || panel.contentView == nil || strip.showingPermission != needsPermission {
                strip.showingPermission = needsPermission
                let hugs: HorizontalAlignment = strip.side == .right ? .leading : .trailing
                panel.contentView = needsPermission
                    ? host(AccessibilityNeededView(hugs: hugs))
                    : host(AppMenuStripView(model: strip.model, height: frame.height, hugs: hugs))
            }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func host<V: View>(_ view: V) -> NSView {
        let host = NSHostingView(rootView: view.injecting(state))
        host.sizingOptions = []
        return host
    }

    private func makePanel() -> NSPanel {
        let panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        // Just below the Dock, so magnified icons and labels pass over it.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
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

/// Shown in a tray while CleanSpace can't use Accessibility: without it
/// windows slide under the Dock and app menus can't be read.
struct AccessibilityNeededView: View {
    var hugs: HorizontalAlignment = .leading
    var body: some View {
        MenuTray(hugs: hugs) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill").font(.system(size: 15)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow Accessibility").font(.system(size: 12, weight: .semibold))
                    Text("Keeps windows above the Dock and shows app menus here.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: 230, alignment: .leading)
                Button("Open Settings") { WindowManager.requestAccess() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 6)
        }
    }
}

private final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
