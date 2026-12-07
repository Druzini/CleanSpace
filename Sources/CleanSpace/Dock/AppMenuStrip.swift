import AppKit
import ApplicationServices
import SwiftUI
import Combine

// App menus (File, Edit, View…) in the free strips left and right of the Dock.
// Windows stop above the Dock, so those strips are empty space. Each strip shows
// the menus of the window snapped above it; the menus open *inside* the strip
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

/// Compact, menu-like look: the strip fills its whole corner (screen edge to
/// Dock, window bottom to screen bottom) and every option sits in its own cell
/// with hairline borders between them.
enum StripLook {
    static let line = Color(nsColor: .separatorColor)
    static let itemWidth: CGFloat = 190
    static let maxRows = 3
    static let minRowHeight: CGFloat = 22
    /// How far a strip reaches under the Dock's rounded, flared side so no gap
    /// shows between them (the Dock bubble's flare plus its corner radius).
    static let dockOverlap: CGFloat = EdgeBubble.flareSize + 22
}

struct StripTile<Content: View>: View {
    /// Space on each side hidden under the Dock (the background still fills it).
    var tucked: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.leading, tucked.leading)
            .padding(.trailing, tucked.trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(VisualEffect(material: .menu))
            .overlay(alignment: .top) { Rectangle().fill(StripLook.line).frame(height: 1) }
            .clipped()
    }
}

/// One strip's contents: the app's menu titles, or an opened menu's items.
struct AppMenuStripView: View {
    @ObservedObject var model: AppMenuModel
    let height: CGFloat
    var tucked: (leading: CGFloat, trailing: CGFloat) = (0, 0)

    @State private var leaveTask: Task<Void, Never>?

    /// As many rows as fit, up to three, sharing the full height.
    private var rows: Int { max(1, min(StripLook.maxRows, Int(height / StripLook.minRowHeight))) }
    private var rowHeight: CGFloat { floor(height / CGFloat(rows)) }

    var body: some View {
        StripTile(tucked: tucked) {
            if model.path.isEmpty {
                titles
            } else {
                HStack(spacing: 0) {
                    breadcrumb
                    CellLine(vertical: true, inset: 10)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: Array(repeating: GridItem(.fixed(rowHeight), spacing: 0), count: rows), spacing: 0) {
                            ForEach(model.items) { item in
                                MenuCell(item: item, height: rowHeight) { model.select(item) }
                            }
                        }
                    }
                    .id(model.path.map(\.id))   // each menu starts scrolled to its beginning
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.path.map(\.id))
        .onHover { inside in
            leaveTask?.cancel()
            if inside {
                if model.path.isEmpty { model.reload() }   // menus change with the app's state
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

    /// The menu bar, sideways: the app, then one full-height cell per menu title.
    private var titles: some View {
        HStack(spacing: 0) {
            if let icon = model.appIcon {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                    .frame(width: 40).frame(maxHeight: .infinity)
                    .help(model.appName)
                CellLine(vertical: true, inset: height * 0.3)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(model.topLevel) { item in
                        TitleCell(title: item.title, bold: item.id == model.topLevel.first?.id) { model.select(item) }
                            .disabled(!item.enabled)
                        if item.id != model.topLevel.last?.id { CellLine(vertical: true, inset: height * 0.3) }
                    }
                }
                .frame(height: height)
            }
        }
    }

    /// Left column of an opened menu: back to the parent menu.
    private var breadcrumb: some View {
        TitleCell(title: model.path.last?.title ?? "", symbol: "chevron.left", bold: true,
                  caption: model.path.count > 1 ? model.path.dropLast().map(\.title).joined(separator: " › ") : nil,
                  action: model.back)
            .help("Back")
            .frame(maxWidth: 140)
    }
}

/// A short hairline between cells: it stops before the cell's edges, like the
/// separators in a native menu, so the cells read as one surface.
private struct CellLine: View {
    let vertical: Bool
    var inset: CGFloat = 6
    var body: some View {
        Rectangle().fill(StripLook.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .padding(vertical ? .vertical : .horizontal, inset)
    }
}

/// A menu title as a full-height cell, highlighted like an open menu on hover.
private struct TitleCell: View {
    let title: String
    var symbol: String? = nil
    var bold = false
    var caption: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                    Text(title).font(.system(size: 12, weight: bold ? .semibold : .regular)).lineLimit(1)
                }
                if let caption {
                    Text(caption).font(.system(size: 10)).lineLimit(1)
                        .foregroundStyle(hovering ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .foregroundStyle(hovering ? Color.white : Color.primary)
            .background(hovering ? Color.accentColor : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hovering = $0 }
    }
}

/// A menu item as a bordered cell: check, title, shortcut or ›.
private struct MenuCell: View {
    let item: AppMenuItem
    let height: CGFloat
    let action: () -> Void
    @State private var hovering = false

    private var highlighted: Bool { hovering && item.enabled }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                    .opacity(item.isChecked ? 1 : 0)
                Text(item.title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 8)
                if let shortcut = item.shortcut {
                    Text(shortcut).font(.system(size: 11))
                        .foregroundStyle(highlighted ? Color.white.opacity(0.85) : Color.secondary)
                } else if item.hasSubmenu {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 10)
            .frame(width: StripLook.itemWidth, height: height)
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .background(highlighted ? Color.accentColor : .clear)
            .overlay(alignment: .trailing) { CellLine(vertical: true, inset: 5) }
            .overlay(alignment: .bottom) { CellLine(vertical: false, inset: 10) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.45)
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

/// Places a strip on each side of the Dock, at exactly the height windows leave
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

    /// Where a strip goes, or nil when there's no room. Pure; screen coordinates (bottom-left origin).
    nonisolated static func frame(_ side: Side, screen: CGRect, dockFrame: CGRect, reserved: CGFloat) -> CGRect? {
        // Edge to edge: from the Dock's side to the screen's side, nothing left over.
        let minX = side == .right ? dockFrame.maxX : screen.minX
        let maxX = side == .right ? screen.maxX : dockFrame.minX
        guard reserved >= 44, maxX - minX >= minimumWidth else { return nil }
        return CGRect(x: minX, y: screen.minY, width: maxX - minX, height: reserved).integral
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
            // Reach under the Dock's flared side so strip and Dock meet with no gap.
            let overlap = StripLook.dockOverlap
            let frame = strip.side == .right
                ? CGRect(x: visible.minX - overlap, y: visible.minY, width: visible.width + overlap, height: visible.height)
                : CGRect(x: visible.minX, y: visible.minY, width: visible.width + overlap, height: visible.height)
            let tucked: (CGFloat, CGFloat) = strip.side == .right ? (overlap, 0) : (0, overlap)
            if panel.frame.size != frame.size || panel.contentView == nil || strip.showingPermission != needsPermission {
                strip.showingPermission = needsPermission
                let host: NSView = needsPermission
                    ? NSHostingView(rootView: AccessibilityNeededView(tucked: tucked))
                    : NSHostingView(rootView: AppMenuStripView(model: strip.model, height: frame.height, tucked: tucked))
                (host as? NSHostingView<AccessibilityNeededView>)?.sizingOptions = []
                (host as? NSHostingView<AppMenuStripView>)?.sizingOptions = []
                panel.contentView = host
            }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        // Just below the Dock, which draws over the part tucked under it.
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

/// Shown in a strip while CleanSpace can't use Accessibility: without it
/// windows slide under the Dock and app menus can't be read.
struct AccessibilityNeededView: View {
    var tucked: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    var body: some View {
        StripTile(tucked: tucked) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill").font(.system(size: 15)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow Accessibility").font(.system(size: 12, weight: .semibold))
                    Text("Keeps windows above the Dock and shows app menus here.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 6)
                Button("Open Settings") { WindowManager.requestAccess() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
        }
    }
}

private final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
