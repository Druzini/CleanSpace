import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Styles: pick, create, duplicate and edit styles.
struct StylesSettings: View {
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var state: AppState
    @State private var selection: String?
    @State private var path: [String] = []
    @ObservedObject private var router = SettingsRouter.shared

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                SettingsPaneHeader(pane: .styles)
                Section {
                    ForEach(styles.styles) { style in
                        NavigationLink(value: style.id) {
                            HStack(spacing: 10) {
                                Image(systemName: style.symbol)
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(style.seed))
                                Text(style.name)
                                Spacer()
                                if style.id == styles.activeID {
                                    Text("In use").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contextMenu {
                            Button("Use This Style") { state.applyStyle(style.id) }
                            Button("Duplicate") { selection = style.id; duplicateSelected() }
                            Button("Export…") { state.exportStyle(style.id) }
                            if !style.isBuiltIn {
                                Button("Delete", role: .destructive) { selection = style.id; deleteSelected() }
                            }
                        }
                    }
                } header: {
                    Text("Styles")
                } footer: {
                    HStack {
                        Spacer()
                        Button("Import Style…") { state.importStyle() }
                        Button("Duplicate Current Style") { selection = styles.activeID; duplicateSelected() }
                    }
                }
                AutoSwitchSettings()
            }
            .formStyle(.grouped)
            .navigationDestination(for: String.self) { id in
                if let index = styles.styles.firstIndex(where: { $0.id == id }) {
                    StyleEditor(style: $styles.styles[index])
                        .navigationTitle(styles.styles[index].name)
                        .toolbar {
                            if id != styles.activeID {
                                Button("Use Style") { state.applyStyle(id) }
                            }
                        }
                }
            }
        .onAppear(perform: openRequestedStyle)
        .onChange(of: router.styleID) { _, _ in openRequestedStyle() }
        }
    }

    private func duplicateSelected() {
        guard let source = selection, let newID = styles.duplicate(source) else { return }
        home.copyLayout(from: source, to: newID)
        selection = newID
    }

    /// Opens the style the pencil (or anything else) asked for.
    private func openRequestedStyle() {
        guard let id = router.styleID else { return }
        router.styleID = nil
        path = [id]
    }

    private func deleteSelected() {
        guard let id = selection else { return }
        let wasActive = id == styles.activeID
        styles.delete(id)
        if wasActive { state.applyStyle(styles.activeID) }
        selection = styles.activeID
    }
}

/// Styles that change by themselves: by time, by display, and with a macOS Focus.
private struct AutoSwitchSettings: View {
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var auto: AutoSwitchController
    @State private var copied: String?

    var body: some View {
        Section {
            Toggle("Switch styles automatically", isOn: $auto.rules.isOn)
            if auto.rules.isOn {
                ForEach($auto.rules.times) { $rule in
                    HStack {
                        DatePicker("From", selection: date($rule.minute), displayedComponents: .hourAndMinute)
                            .fixedSize()
                        Spacer()
                        stylePicker("Style", selection: $rule.styleID).labelsHidden().fixedSize()
                        Button { auto.rules.times.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove this time")
                    }
                }
                Button("Add Time…") { addTime() }
                Picker("With an external display", selection: $auto.rules.displayStyleID) {
                    Text("No change").tag(String?.none)
                    Divider()
                    ForEach(styles.styles) { Text($0.name).tag(String?.some($0.id)) }
                }
            }
        } header: {
            Text("Automatic Switching")
        } footer: {
            Text("A style you pick yourself stays until the next time or display change.")
        }
        Section {
            LabeledContent("When a Focus turns on") {
                Menu(copied.map { $0 == StyleLink.autoURL ? "Copy Link" : "Copied" } ?? "Copy Link") {
                    ForEach(styles.styles) { style in Button(style.name) { copy(StyleLink.url(for: style.id)) } }
                }
                .fixedSize()
            }
            LabeledContent("When it turns off, go back") {
                Button(copied == StyleLink.autoURL ? "Copied" : "Copy Link") { copy(StyleLink.autoURL) }
            }
            Button("Open Shortcuts") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
            }
        } header: {
            Text("With a macOS Focus")
        } footer: {
            Text("On macOS 26 or later: in Shortcuts ▸ Automation, add a Focus automation that runs Open URLs with the first link. Add a second one, for when the Focus turns off, with the other link.")
        }
    }

    private func copy(_ link: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        copied = link
    }

    private func stylePicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(styles.styles) { Text($0.name).tag($0.id) }
        }
    }

    /// Suggests what's missing: work in the morning, then something calmer in the evening.
    private func addTime() {
        let used = Set(auto.rules.times.map(\.minute))
        let minute = [9 * 60, 18 * 60, 22 * 60].first { !used.contains($0) }
            ?? (0..<24).map { $0 * 60 }.first { !used.contains($0) } ?? 12 * 60
        let wanted = minute == 9 * 60 ? "work" : minute == 18 * 60 ? "media" : "minimal"
        let id = styles.style(wanted)?.id ?? styles.activeID
        auto.rules.times.append(.init(minute: minute, styleID: id))
    }

    private func date(_ minute: Binding<Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding {
            calendar.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: .now) ?? .now
        } set: {
            let parts = calendar.dateComponents([.hour, .minute], from: $0)
            minute.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

private struct StyleEditor: View {
    @Binding var style: Style
    @EnvironmentObject private var styles: StyleStore
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var state: AppState

    var body: some View {
        Form {
            Section {
                StylePreview(style: style, layout: home.layout(for: style.id), screen: home.previewScreen)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack {
                    TextField("Name", text: $style.name)
                    TextField("Symbol", text: $style.symbol).frame(width: 150)
                }
                TextField("Description", text: $style.tagline)
                HStack {
                    if style.id == styles.activeID {
                        Label("Active", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Switch to This Style") { state.applyStyle(style.id) }
                            .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                    Button("Export…") { state.exportStyle(style.id) }
                    if style.isBuiltIn {
                        Button("Restore Defaults") {
                            styles.resetToPreset(style.id)
                            styles.fillPhotos(from: .shared)
                        }
                    }
                }
            }

            Section("Wallpaper") {
                HStack {
                    if let path = style.customWallpaperPath {
                        Text(PhotoLibrary.shared.photo(atPath: path)?.credit ?? URL(fileURLWithPath: path).lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose Image…") { chooseImage() }
                }
                PhotoGallery(selectedPath: $style.customWallpaperPath)
                LabeledContent("Dim") { Slider(value: $style.dim, in: 0...0.6) }
            }

            Section("Look") {
                Picker("Widgets", selection: $style.look) {
                    ForEach(WidgetLook.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if style.derivedColors != nil {
                    Toggle("Accent from the wallpaper", isOn: Binding(
                        get: { style.manualAccent != true },
                        set: { auto in
                            if !auto { style.accentHex = style.accent.hexString }
                            style.manualAccent = auto ? nil : true
                        }))
                }
                ColorPicker("Accent", selection: Binding(
                    get: { style.accent },
                    set: { style.accentHex = $0.hexString; style.manualAccent = style.derivedColors == nil ? nil : true }),
                    supportsOpacity: false)
                Picker("Font", selection: $style.font) {
                    ForEach(StyleFont.allCases) { Text($0.title).tag($0) }
                }
                Picker("Headline", selection: $style.headline) {
                    ForEach(Headline.allCases) { Text($0.title).tag($0) }
                }
            }

            Section("Screen") {
                Picker("Dock", selection: $style.dockShape) {
                    ForEach(DockShape.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Hide the menu bar (shows when you point at the top)", isOn: $style.hideMenuBar)
                if style.id == styles.activeID {
                    HStack {
                        Button("Reset Widgets to This Style's Default") { home.resetToPreset() }
                        Button("Arrange Around the Wallpaper") { home.arrangeAroundWallpaper() }
                    }
                }
            }

            Section {
                ForEach(style.blockedApps, id: \.self) { bundleID in
                    HStack {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                            Text(DockOrdering.displayName(url.path))
                        } else {
                            Text(bundleID).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { style.blockedApps.removeAll { $0 == bundleID } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Add App…") { pickBlockedApps() }
                    Spacer()
                    Picker("When opened", selection: $style.blockMode) {
                        ForEach(BlockMode.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
            } header: {
                Text("Paused Apps")
            } footer: {
                Text("While this style is on, these apps are kept out of the way. They come back when you switch styles.")
            }
        }
        .formStyle(.grouped)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        style.customWallpaperPath = url.path
        // Copy it into the library, so it's analysed and keeps working if the original moves.
        Task {
            let library = PhotoLibrary.shared
            if let photo = await library.importFile(url) {
                style.customWallpaperPath = library.url(of: photo).path
            }
        }
    }

    private func pickBlockedApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !style.blockedApps.contains(id) {
                style.blockedApps.append(id)
            }
        }
    }
}
