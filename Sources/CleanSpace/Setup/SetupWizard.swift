import SwiftUI
import EventKit

/// Hosts the first-run setup in a normal titled window.
@MainActor
final class SetupWindowController {
    private var window: NSWindow?

    func show(state: AppState, onFinish: @escaping () -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.title = "Welcome to CleanSpace"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SetupWizardView { [weak self] in
            self?.window?.close()
            self?.window = nil
            onFinish()
        }.injecting(state))
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// A plain window for Settings, usable from AppKit-hosted views (desktop, Dock).
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(state: AppState) {
        if window == nil {
            // Like System Settings: full-height sidebar under a unified toolbar.
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "CleanSpace Settings"
            window.titlebarAppearsTransparent = true
            window.toolbar = NSToolbar(identifier: "settings")
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 760, height: 560)
            window.setFrameAutosaveName("CleanSpaceSettings")
            window.contentViewController = NSHostingController(rootView: SettingsView().injecting(state))
            window.setContentSize(NSSize(width: 780, height: 620))
            window.center()
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct SetupWizardView: View {
    let finish: () -> Void

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var takeover: SystemTakeover
    @EnvironmentObject private var dock: DockModel
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var state: AppState

    @State private var step = Step.welcome
    @State private var replaceDock = true
    @State private var importDock = true
    @State private var hideIcons = true
    @State private var chosenStyle = StylePresets.defaultID

    enum Step: Int, CaseIterable { case welcome, dock, desktop, permissions, widgets, done }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .dock: dockStep
                case .desktop: desktopStep
                case .permissions: PermissionsStep()
                case .widgets: widgetsStep
                case .done: doneStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 48)
            .padding(.top, 48)

            Divider()
            HStack {
                ProgressDots(current: step.rawValue, total: Step.allCases.count)
                Spacer()
                if step != .welcome {
                    Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .welcome }
                }
                Button(step == .done ? "Start CleanSpace" : "Continue") {
                    if step == .done { complete() } else { step = Step(rawValue: step.rawValue + 1) ?? .done }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 760, height: 600)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 64)).foregroundStyle(.tint)
            Text("Make your Mac yours").font(.largeTitle.bold())
            Text("CleanSpace replaces the desktop, the Dock and the app launcher with a calm, customizable home screen.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Label("Everything is reversible. Quitting CleanSpace restores your original macOS Dock and desktop.",
                  systemImage: "arrow.uturn.backward.circle")
                .font(.callout).padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var dockStep: some View {
        StepLayout(symbol: "dock.rectangle", title: "Your Dock",
                   subtitle: "CleanSpace's Dock sits at the bottom of the screen with your favorite and open apps.") {
            Toggle("Replace the macOS Dock", isOn: $replaceDock)
            Toggle("Bring my current Dock apps", isOn: $importDock).disabled(!replaceDock)
            if replaceDock && importDock {
                let apps = DockOrdering.systemDockApps()
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(apps, id: \.self) { path in
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable().frame(width: 40, height: 40)
                        }
                    }
                }
                .frame(height: 48)
            }
        }
    }

    private var desktopStep: some View {
        StepLayout(symbol: "menubar.dock.rectangle", title: "Your Desktop",
                   subtitle: "Finder's icons are hidden so your home screen of widgets takes their place. Your files stay in ~/Desktop and show up in the Inbox widget.") {
            Toggle("Hide Finder desktop icons", isOn: $hideIcons)
        }
    }

    private var widgetsStep: some View {
        StepLayout(symbol: "paintpalette", title: "Pick a starting Style",
                   subtitle: "Each Style is a whole environment: wallpaper, widgets, Dock and focus rules. Switch anytime from the Dock's Styles button.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 12)], spacing: 12) {
                ForEach(styles.styles) { style in
                    StyleCard(style: style, layout: home.layout(for: style.id), screen: home.previewScreen,
                              isActive: style.id == chosenStyle, isHighlighted: false, number: nil)
                        .onTapGesture { chosenStyle = style.id }
                }
            }
        }
    }

    private var doneStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundStyle(.green)
            Text("All set").font(.largeTitle.bold())
            Text("Your screen will refresh for a moment while the Dock and Finder restart.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 6) {
                Label("The Styles button in the Dock switches your whole setup", systemImage: "paintpalette")
                Label("Right-click the desktop to edit widgets", systemImage: "cursorarrow.click.2")
                Label("The grid button in the Dock opens all apps", systemImage: "square.grid.3x3.fill")
                Label("The ✨ menu bar icon has every switch", systemImage: "sparkles")
            }
            .font(.callout)
        }
    }

    private func complete() {
        if replaceDock && importDock { dock.importFromSystemDock() }
        state.applyStyle(chosenStyle)
        settings.setupCompleted = true
        takeover.setOptions(hideDock: replaceDock, hideFinderIcons: hideIcons)
        if replaceDock || hideIcons { takeover.enable() } else if takeover.isEnabled { takeover.disable() }
        finish()
    }
}

private struct PermissionsStep: View {
    @ObservedObject private var events = EventService.shared
    @State private var accessibility = WindowManager.isTrusted

    var body: some View {
        StepLayout(symbol: "lock.shield", title: "Permissions",
                   subtitle: "Optional. Grant only what you want to use; you can do this later from each widget.") {
            PermissionRow(title: "Accessibility", detail: "Restore window layouts in Workspaces",
                          granted: accessibility) { WindowManager.requestAccess() }
            PermissionRow(title: "Calendar", detail: "Show upcoming events",
                          granted: events.calendarAccess == .fullAccess) { Task { await events.requestCalendar() } }
            PermissionRow(title: "Reminders", detail: "Show and complete reminders",
                          granted: events.reminderAccess == .fullAccess) { Task { await events.requestReminders() } }
        }
        .task {
            while !Task.isCancelled {
                accessibility = WindowManager.isTrusted
                events.refreshStatus()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let request: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: request)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct StepLayout<Content: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.tint)
            Text(title).font(.title.bold())
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) { content }.padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProgressDots: View {
    let current: Int
    let total: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Circle().fill(i == current ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
    }
}
