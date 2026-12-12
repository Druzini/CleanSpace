import AppKit
import Combine

/// When styles change by themselves: at times of day, and while an external display is connected.
struct AutoSwitchRules: Codable, Equatable {
    struct Time: Codable, Equatable, Identifiable {
        var id = UUID()
        /// Minutes after midnight.
        var minute: Int
        var styleID: String
    }
    var isOn = false
    var times: [Time] = []
    /// The style to use while an external display is connected.
    var displayStyleID: String?
}

/// Decides when to switch. It acts only when something *happens* (a time comes, a display is
/// connected), so a style picked by hand stays until the next event. Pure and stored, so a
/// relaunch doesn't repeat an event that was already handled.
struct AutoSwitcher: Codable {
    /// The last event acted on.
    private var last: String?
    /// The style from before the display took over.
    private var beforeDisplay: String?
    private var displayStyle: String?
    /// The style from before a link (a macOS Focus) took over; while set, rules wait.
    private var beforeLink: String?

    private struct Event { let key: String; let styleID: String; let isDisplay: Bool }

    /// The style to switch to now, or nil to leave things as they are.
    mutating func update(_ rules: AutoSwitchRules, now: Date, external: Bool, current: String,
                         known: Set<String>, calendar: Calendar = .current) -> String? {
        guard beforeLink == nil else { return nil }
        guard rules.isOn else { last = nil; beforeDisplay = nil; displayStyle = nil; return nil }
        let event = Self.event(rules, now: now, external: external, known: known, calendar: calendar)
        guard event?.key != last else { return nil }
        last = event?.key

        var target = event?.styleID
        if event?.isDisplay == true {
            if displayStyle == nil { beforeDisplay = current }
            displayStyle = event?.styleID
        } else {
            // The display is gone and no time rule speaks: back to the earlier style,
            // unless the user moved on to another one meanwhile.
            if event == nil, let shown = displayStyle, current == shown { target = beforeDisplay }
            displayStyle = nil
            beforeDisplay = nil
        }
        guard let target, target != current, known.contains(target) else { return nil }
        return target
    }

    /// A link is about to show its style: rules wait until `release`.
    mutating func hold(current: String) {
        if beforeLink == nil { beforeLink = current }
    }

    /// A hand-picked style ends a link's hold, so rules go on as usual.
    mutating func pickedByHand() { beforeLink = nil }

    /// The link is over: the style the rules want now, or the one from before it.
    mutating func release(_ rules: AutoSwitchRules, now: Date, external: Bool, current: String,
                          known: Set<String>, calendar: Calendar = .current) -> String? {
        guard let before = beforeLink else { return nil }
        beforeLink = nil
        let wanted = update(rules, now: now, external: external, current: before, known: known, calendar: calendar)
        let target = wanted ?? before
        guard target != current, known.contains(target) else { return nil }
        return target
    }

    private static func event(_ rules: AutoSwitchRules, now: Date, external: Bool, known: Set<String>,
                              calendar: Calendar) -> Event? {
        if external, let id = rules.displayStyleID, known.contains(id) {
            return Event(key: "display|\(id)", styleID: id, isDisplay: true)
        }
        let times = rules.times.filter { known.contains($0.styleID) }.sorted { $0.minute < $1.minute }
        guard let latest = times.last else { return nil }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        // Before the day's first time, last night's is still on.
        let today = times.last { $0.minute <= minute }
        let rule = today ?? latest
        let day = today == nil ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        let d = calendar.dateComponents([.year, .month, .day], from: day)
        return Event(key: "time|\(d.year ?? 0)-\(d.month ?? 0)-\(d.day ?? 0)|\(rule.minute)|\(rule.styleID)",
                     styleID: rule.styleID, isDisplay: false)
    }
}

/// `cleanspace://style/<id or name>` switches style; `cleanspace://style/auto` goes back.
/// Shortcuts opens these when a macOS Focus turns on or off.
enum StyleLink: Equatable {
    case style(String), auto

    static func parse(_ url: URL, styles: [(id: String, name: String)]) -> StyleLink? {
        guard url.scheme?.lowercased() == "cleanspace", url.host()?.lowercased() == "style" else { return nil }
        let name = url.lastPathComponent
        if name.lowercased() == "auto" { return .auto }
        let match = styles.first { $0.id == name } ?? styles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return match.map { .style($0.id) }
    }

    static func url(for styleID: String) -> String { "cleanspace://style/\(styleID)" }
    static let autoURL = "cleanspace://style/auto"
}

/// Watches the clock and the displays, and switches styles by the user's rules.
@MainActor
final class AutoSwitchController: ObservableObject {
    @Published var rules: AutoSwitchRules { didSet { save() } }

    private var switcher: AutoSwitcher
    private unowned let state: AppState
    private let defaults = AppEnvironment.defaults
    private var observers: [NSObjectProtocol] = []
    private var edits: AnyCancellable?
    private var timer: Timer?

    init(state: AppState) {
        self.state = state
        func load<T: Decodable>(_ key: String) -> T? {
            AppEnvironment.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        rules = load("autoSwitch.rules") ?? AutoSwitchRules()
        switcher = load("autoSwitch.state") ?? AutoSwitcher()
    }

    static var hasExternalDisplay: Bool {
        NSScreen.screens.contains { $0.displayID.map { CGDisplayIsBuiltin($0) == 0 } ?? false }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                // Displays come and go a few times while they settle.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.check() }
            })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.check() }
            })
        // A moment after the last edit, so turning through the hours doesn't flip styles.
        edits = $rules.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main).sink { [weak self] _ in self?.check() }
        check()
    }

    private func check() {
        // Never under the user's hands: an edit in progress finishes first.
        guard !state.home.isEditing else { return }
        let target = switcher.update(rules, now: .now, external: Self.hasExternalDisplay,
                                     current: state.styles.activeID, known: known)
        saveSwitcher()
        if let target { show(target, why: "rule") }
    }

    /// Opens a `cleanspace://` link.
    func open(_ url: URL) {
        switch StyleLink.parse(url, styles: state.styles.styles.map { ($0.id, $0.name) }) {
        case .style(let id):
            switcher.hold(current: state.styles.activeID)
            saveSwitcher()
            if id != state.styles.activeID { show(id, why: "link") }
        case .auto:
            let target = switcher.release(rules, now: .now, external: Self.hasExternalDisplay,
                                          current: state.styles.activeID, known: known)
            saveSwitcher()
            if let target { show(target, why: "link ended") }
        case nil:
            Log.style.notice("link: not a style link")
        }
    }

    func pickedByHand() {
        switcher.pickedByHand()
        saveSwitcher()
    }

    private var known: Set<String> { Set(state.styles.styles.map(\.id)) }

    private func show(_ id: String, why: String) {
        Log.style.notice("auto switch to \(id, privacy: .public) (\(why, privacy: .public))")
        state.applyStyle(id, byHand: false)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: "autoSwitch.rules") }
    }

    private func saveSwitcher() {
        if let data = try? JSONEncoder().encode(switcher), data != defaults.data(forKey: "autoSwitch.state") {
            defaults.set(data, forKey: "autoSwitch.state")
        }
    }
}
