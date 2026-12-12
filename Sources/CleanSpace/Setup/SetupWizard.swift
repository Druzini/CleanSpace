import SwiftUI

/// Hosts the first-run setup in a normal titled window.
@MainActor
final class SetupWindowController {
    private var window: NSWindow?

    func show(state: AppState, onFinish: @escaping () -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SetupWizardView.size.width, height: SetupWizardView.size.height),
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
            // A solid title bar of its own: content scrolls below it, never under it.
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "CleanSpace Settings"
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

/// What the setup knows and suggests; survives going back and forth.
@MainActor
final class SetupModel: ObservableObject {
    @Published var profile: UserProfile?
    @Published private(set) var draft: DeskDraft?
    /// A style picked by hand instead of the suggestion.
    @Published var pickedStyle: String?
    private var context = RecipeMaker.Context()
    private var attempt = 0

    func load(_ state: AppState) async {
        guard profile == nil else { return }
        // First run: the home screen isn't up yet, so the preview asks the display itself.
        if state.home.screenSize == nil, let screen = NSScreen.screens.first { state.home.updateScreen(screen.frame.size) }
        context = await state.assemblyContext()
        Log.app.notice("setup: \(self.context.apps.count) apps in use, \(self.context.photos.count) photos")
        profile = UserProfile.make(from: context.apps)
    }

    /// The first suggestion for the profile as it is now.
    func suggest(_ state: AppState) {
        attempt = 0
        pickedStyle = nil
        rebuild(state)
    }

    func another(_ state: AppState) {
        attempt += 1
        pickedStyle = nil
        rebuild(state)
    }

    private func rebuild(_ state: AppState) {
        draft = state.draft(RecipeMaker.make(profile ?? UserProfile(lines: []), context, attempt: attempt))
    }
}

struct SetupWizardView: View {
    static let size = CGSize(width: 880, height: 680)

    @StateObject var model = SetupModel()
    @State var step = Step.welcome
    let finish: () -> Void

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var takeover: SystemTakeover
    @EnvironmentObject private var dock: DockModel
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var state: AppState

    @State private var replaceDock = true
    @State private var hideIcons = true

    enum Step: Int, CaseIterable { case welcome, you, desktop, finish }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .you: you
                case .desktop: desktop
                case .finish: finishStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 48)
            .padding(.vertical, 24)

            Divider()
            HStack {
                ProgressDots(current: step.rawValue, total: Step.allCases.count)
                Spacer()
                if step != .welcome { Button("Back") { go(-1) } }
                Button(nextTitle) { step == .finish ? complete() : go(1) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(step == .you && model.profile == nil)
            }
            .controlSize(.large)
            .padding(16)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .task { await model.load(state) }
        .onAppear {
            guard settings.setupCompleted else { return }
            replaceDock = takeover.hideDock
            hideIcons = takeover.hideFinderIcons
        }
    }

    private var nextTitle: String {
        switch step {
        case .welcome: "Continue"
        case .you: "Build My Desktop"
        case .desktop: "Use This Desktop"
        case .finish: "Start CleanSpace"
        }
    }

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        // Corrections made on "you" change the suggestion; coming back from the end keeps it.
        if next == .desktop, delta > 0 { model.suggest(state) }
        step = next
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles.rectangle.stack").font(.system(size: 72, weight: .light)).foregroundStyle(.tint)
            Text("A desktop built around you").font(.system(size: 34, weight: .bold))
            Text("CleanSpace looks at which apps you use and puts together a home screen, a Dock and a wallpaper that fit. You can change all of it.")
                .font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 520)
            VStack(alignment: .leading, spacing: 10) {
                Label("Nothing leaves your Mac. Only apps and the days you opened them are read.", systemImage: "lock")
                Label("Quitting CleanSpace brings your own Dock and desktop back.", systemImage: "arrow.uturn.backward")
            }
            .padding(.top, 12)
        }
    }

    private var you: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepTitle("This is how I see you", "From the last 90 days. Switch off what's wrong, and put what matters most first.")
            if let profile = model.profile {
                if profile.lines.isEmpty {
                    Text("There isn't enough here to go on yet. Add what you do, or continue for a simple desktop.")
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(profile.lines) { line in
                        if line.id != profile.lines.first?.id { Divider() }
                        ProfileRow(line: line, isMain: profile.active.first == line.interest,
                                   isOn: Binding(get: { line.isOn }, set: { on in
                                       if let i = model.profile?.lines.firstIndex(where: { $0.id == line.id }) { model.profile?.lines[i].isOn = on }
                                   }),
                                   makeMain: { withAnimation(.snappy) { model.profile?.makeMain(line.interest) } })
                    }
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if !profile.missing.isEmpty {
                    Menu("Add Something…") {
                        ForEach(profile.missing) { i in
                            Button { withAnimation(.snappy) { model.profile?.add(i) } } label: { Label(i.shortTitle, systemImage: i.symbol) }
                        }
                    }
                    .fixedSize()
                }
            } else {
                ProgressView("Looking at your apps…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
    }

    private var desktop: some View {
        VStack(spacing: 14) {
            let picked = model.pickedStyle.flatMap(styles.style)
            if let picked {
                preview(picked, home.layout(for: picked.id), DockModel.initialApps(for: picked.id, base: dock.pinned))
            } else if let draft = model.draft {
                preview(draft.style, draft.widgets, draft.recipe.dock)
            }
            HStack(spacing: 10) {
                Button { model.another(state) } label: { Label("Show Me Another", systemImage: "arrow.triangle.2.circlepath") }
                Menu(picked.map { "Style: \($0.name)" } ?? "Pick a Style Instead") {
                    ForEach(styles.styles) { style in
                        Button { model.pickedStyle = style.id } label: { Label(style.name, systemImage: style.symbol) }
                    }
                }
                .fixedSize()
            }
            Text("Widgets that still need your permission show sample content here.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func preview(_ style: Style, _ widgets: [WidgetInstance], _ dock: [String]) -> some View {
        // As wide as the window, unless the screen is tall: then as high as there's room for.
        let screen = home.previewScreen
        let width = min(Self.size.width - 96, 490 * screen.width / screen.height)
        return DeskPreview(style: style, widgets: widgets, dock: dock, screen: screen, width: width)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
            .id(style.id)
            .transition(.opacity)
    }

    private var finishStep: some View {
        let picked = model.pickedStyle.map { home.layout(for: $0) } ?? model.draft?.widgets ?? []
        let needed = Permission.needed(for: picked.map(\.kind), replacesDock: replaceDock)
        return VStack(alignment: .leading, spacing: 0) {
            StepTitle("Almost there", "Allow what you like. Anything you skip can be turned on later in Settings.")
            if !needed.isEmpty {
                GroupTitle("This desktop uses")
                VStack(spacing: 14) { PermissionList(permissions: needed) }.modifier(GroupCard())
            }
            GroupTitle("On your Mac")
            VStack(spacing: 14) {
                SwitchRow("Replace the macOS Dock", isOn: $replaceDock)
                SwitchRow("Hide the icons on the desktop", isOn: $hideIcons)
            }
            .modifier(GroupCard())
            Text("The screen refreshes for a moment. Your files stay in the Desktop folder, and Restore macOS in the menu bar undoes everything.")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 10)
            Spacer(minLength: 0)
        }
    }

    private func complete() {
        let id = model.pickedStyle ?? model.draft.map { state.install($0) } ?? styles.activeID
        Log.app.notice("setup: done, style \(id, privacy: .public)")
        state.applyStyle(id)
        settings.setupCompleted = true
        takeover.setOptions(hideDock: replaceDock, hideFinderIcons: hideIcons)
        if replaceDock || hideIcons { takeover.enable() } else if takeover.isEnabled { takeover.disable() }
        finish()
    }
}

private struct StepTitle: View {
    let title: String, subtitle: String
    init(_ title: String, _ subtitle: String) { self.title = title; self.subtitle = subtitle }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 28, weight: .bold))
            Text(subtitle).foregroundStyle(.secondary)
        }
    }
}

private struct GroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.headline).padding(.top, 24).padding(.bottom, 8) }
}

private struct GroupCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(16).frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

private struct ProfileRow: View {
    let line: ProfileLine
    let isMain: Bool
    @Binding var isOn: Bool
    let makeMain: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: line.interest.symbol).font(.system(size: 17)).frame(width: 28)
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            VStack(alignment: .leading, spacing: 2) {
                Text(line.interest.title).font(.headline)
                if !line.apps.isEmpty {
                    Text(line.apps.joined(separator: ", ") + (line.isOld ? ". Not lately." : "")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .opacity(isOn ? 1 : 0.55)
            Spacer()
            if isMain {
                Text("Most important").font(.callout).foregroundStyle(.secondary)
            } else if isOn {
                Button("Make First", action: makeMain).controlSize(.small)
            }
            Toggle(line.interest.title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }
}

private struct ProgressDots: View {
    let current: Int
    let total: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Circle().fill(i == current ? Color.accentColor : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(total)")
    }
}
