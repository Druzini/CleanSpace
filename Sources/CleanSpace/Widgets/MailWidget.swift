import SwiftUI
import AppKit

// MARK: - Model (pure, unit-tested)

struct MailAccount: Hashable {
    var name: String
    var server: String
    var unread: Int
    var isGmail: Bool { MailRead.isGmail(server) }
}

struct MailMessage: Hashable, Identifiable {
    var id: String { messageID.isEmpty ? "\(account)|\(sender)|\(subject)|\(received.timeIntervalSince1970)" : messageID }
    var account: String
    var received: Date
    var messageID: String
    var sender: String
    var subject: String

    /// "Noa Levi <noa@x.com>" → "Noa Levi"; a bare address stays as it is.
    var senderName: String { MailRead.displayName(sender) }

    /// Opens this message in Mail.
    var url: URL? {
        guard !messageID.isEmpty else { return nil }
        let id = messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        guard let encoded = "<\(id)>".addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "@.-_"))) else { return nil }
        return URL(string: "message://\(encoded)")
    }
}

/// Where the unread mail came from.
enum MailSourceKind: Hashable {
    /// Apple Mail: counts per account and the newest unread messages.
    case mailApp
    /// Gmail open in a browser tab: only the inbox count from the tab's title.
    case browser(String)
}

struct MailSnapshot: Hashable {
    var source: MailSourceKind
    var accounts: [MailAccount] = []
    var messages: [MailMessage] = []

    var unread: Int { accounts.reduce(0) { $0 + $1.unread } }

    /// Only Gmail accounts when there are any (unless every account is wanted).
    func filtered(gmailOnly: Bool) -> MailSnapshot {
        guard gmailOnly, accounts.contains(where: \.isGmail) else { return self }
        let keep = Set(accounts.filter(\.isGmail).map(\.name))
        var copy = self
        copy.accounts = accounts.filter { keep.contains($0.name) }
        copy.messages = messages.filter { keep.contains($0.account) }
        return copy
    }

    /// True when what's shown is Gmail (a Gmail account, or a Gmail tab).
    var isGmail: Bool {
        if case .browser = source { return true }
        return !accounts.isEmpty && accounts.allSatisfy(\.isGmail)
    }
}

enum MailRead {
    static func isGmail(_ server: String) -> Bool {
        let s = server.lowercased()
        return s.contains("gmail") || s.contains("googlemail") || s.contains("google.com")
    }

    static func displayName(_ sender: String) -> String {
        let s = sender.trimmingCharacters(in: .whitespaces)
        if let lt = s.firstIndex(of: "<") {
            let name = s[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !name.isEmpty { return name }
            return String(s[s.index(after: lt)...]).trimmingCharacters(in: CharacterSet(charactersIn: "> "))
        }
        return s
    }

    /// Parses the Mail script's lines:
    /// `A⇥name⇥server⇥unread` and `M⇥account⇥secondsAgo⇥messageID⇥sender⇥subject`.
    static func parse(_ output: String, now: Date = Date()) -> MailSnapshot {
        var snapshot = MailSnapshot(source: .mailApp)
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            if f.first == "A", f.count >= 4 {
                snapshot.accounts.append(MailAccount(name: f[1], server: f[2], unread: Int(f[3].trimmingCharacters(in: .whitespaces)) ?? 0))
            } else if f.first == "M", f.count >= 6 {
                let ago = Double(f[2].replacingOccurrences(of: ",", with: ".")) ?? 0
                snapshot.messages.append(MailMessage(account: f[1], received: now.addingTimeInterval(-ago),
                                                     messageID: f[3], sender: f[4], subject: f[5]))
            }
        }
        snapshot.messages.sort { $0.received > $1.received }
        return snapshot
    }

    /// The inbox count from a Gmail tab, e.g. "Inbox (12) - me@gmail.com - Gmail" → 12.
    /// Nil for tabs that aren't Gmail's inbox (a label, a message, Sent…).
    static func gmailUnread(url: String, title: String) -> Int? {
        guard let u = URL(string: url), u.host == "mail.google.com" else { return nil }
        let fragment = (u.fragment ?? "").lowercased()
        guard fragment.isEmpty || fragment == "inbox" || fragment.hasPrefix("inbox?") else { return nil }
        guard title.hasSuffix("Gmail") else { return nil }
        let head = title.components(separatedBy: " - ").first ?? title
        guard let open = head.lastIndex(of: "("), let close = head.lastIndex(of: ")"), open < close else { return 0 }
        let digits = head[head.index(after: open)..<close].filter(\.isNumber)
        return Int(digits) ?? 0
    }

    /// "now", "5m", "3h", "Tue", "12 Mar".
    static func age(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        if s < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: - Reader

/// Reads unread mail every minute while a widget shows it. Apple Mail first;
/// without Mail running, a Gmail tab in a browser gives the inbox count.
/// Never launches Mail or a browser.
@MainActor
final class MailMonitor: ObservableObject {
    static let shared = MailMonitor()

    enum State: Equatable {
        case loading
        case ready(MailSnapshot)
        /// Neither Mail nor a Gmail tab is open.
        case closed
        /// Mail refused Automation access.
        case denied
    }

    @Published private(set) var state: State = .loading
    private var viewers = 0
    private var timer: Timer?
    private var busy = false
    private let queue = DispatchQueue(label: "app.cleanspace.mail")
    private var observers: [NSObjectProtocol] = []
    nonisolated static let mailID = "com.apple.mail"

    func attach() {
        viewers += 1
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.mailID else { return }
                // Mail needs a moment after launch before it answers.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self?.refresh() } }
            }
        }
    }

    func detach() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate(); timer = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let mail = running.contains(Self.mailID)
        let browsers = NowPlaying.browsers.filter { running.contains($0.id) }
        queue.async {
            var next: State = .closed
            if mail {
                let (output, code) = PlayerScript.execute(MailScript.read)
                if code == -1743 { next = .denied }
                else if let output { next = .ready(MailRead.parse(output)) }
            }
            if next == .closed {
                for browser in browsers {
                    if let count = MailScript.gmailTabUnread(browser) {
                        next = .ready(MailSnapshot(source: .browser(browser.name),
                                                   accounts: [MailAccount(name: "Gmail", server: "gmail", unread: count)]))
                        break
                    }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = false
                    if next != self.state {
                        if case .ready(let s) = next {
                            Log.mail.notice("mail: \(s.accounts.count, privacy: .public) accounts, \(s.unread, privacy: .public) unread")
                        }
                        self.state = next
                    }
                }
            }
        }
    }

    // MARK: Actions

    static func openMail() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: mailID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    static func openGmail() {
        NSWorkspace.shared.open(URL(string: "https://mail.google.com/mail/u/0/#inbox")!)
    }

    static func open(_ message: MailMessage) {
        if let url = message.url { NSWorkspace.shared.open(url) } else { openMail() }
    }

    static func openAutomationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }
}

/// The AppleScript side. Only ever called on MailMonitor's queue.
enum MailScript {
    /// Every enabled account's inbox: its unread count and up to 8 newest unread messages.
    static let read = """
    if application id "com.apple.mail" is not running then return ""
    set sep to character id 9
    set out to ""
    tell application id "com.apple.mail"
        repeat with acc in accounts
            try
                if enabled of acc then
                    set srv to ""
                    try
                        set srv to server name of acc
                    end try
                    set mb to missing value
                    repeat with boxName in {"INBOX", "Inbox"}
                        if mb is missing value then
                            try
                                set mb to mailbox (contents of boxName) of acc
                            end try
                        end if
                    end repeat
                    if mb is not missing value then
                        set accName to name of acc
                        set out to out & "A" & sep & accName & sep & srv & sep & (unread count of mb) & linefeed
                        set msgs to (messages of mb whose read status is false)
                        set n to count of msgs
                        if n > 8 then set n to 8
                        repeat with i from 1 to n
                            set m to item i of msgs
                            set subj to ""
                            try
                                set subj to subject of m
                            end try
                            set out to out & "M" & sep & accName & sep & ((current date) - (date received of m)) & sep & (message id of m) & sep & (sender of m) & sep & subj & linefeed
                        end repeat
                    end if
                end if
            end try
        end repeat
    end tell
    return out
    """

    /// The inbox count from the first Gmail inbox tab in a browser.
    static func gmailTabUnread(_ browser: (id: String, name: String, safari: Bool)) -> Int? {
        let title = browser.safari ? "name" : "title"
        let script = """
        if application id "\(browser.id)" is not running then return ""
        set out to ""
        set sep to character id 9
        tell application id "\(browser.id)"
            repeat with w in windows
                repeat with t in tabs of w
                    set u to URL of t
                    if u contains "mail.google.com" then set out to out & u & sep & (\(title) of t) & linefeed
                end repeat
            end repeat
        end tell
        return out
        """
        guard let output = PlayerScript.execute(script).0 else { return nil }
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            if parts.count == 2, let n = MailRead.gmailUnread(url: parts[0], title: parts[1]) { return n }
        }
        return nil
    }
}

// MARK: - Views

struct MailWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var monitor = MailMonitor.shared

    var body: some View {
        Group {
            switch monitor.state {
            case .loading:
                MailContent(snapshot: .sample(), size: widget.size).redacted(reason: .placeholder)
            case .ready(let snapshot):
                MailContent(snapshot: snapshot.filtered(gmailOnly: !widget.bool("allMail", false)), size: widget.size)
            case .closed:
                MailClosed(size: widget.size)
            case .denied:
                GlassPanel(title: "Gmail", systemImage: "envelope") {
                    WidgetEmptyState(symbol: "lock", title: "Allow CleanSpace to read Mail", actionTitle: "Open Settings",
                                     action: MailMonitor.openAutomationSettings)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { monitor.attach() }
        .onDisappear { monitor.detach() }
    }
}

/// Neither Mail nor Gmail is open: one tap opens either.
struct MailClosed: View {
    let size: WidgetSize
    private var hasMail: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: MailMonitor.mailID) != nil }

    var body: some View {
        GlassPanel(title: "Gmail", systemImage: "envelope") {
            VStack(spacing: 8) {
                MailGlyph(count: nil, diameter: size.h >= 4 ? 72 : 44)
                Text(size == .small ? "Mail is closed" : "Open Mail or Gmail to see your unread mail")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                HStack(spacing: 6) {
                    if hasMail { Button("Mail", action: MailMonitor.openMail) }
                    if size != .small || !hasMail { Button("Gmail", action: MailMonitor.openGmail) }
                }
                .buttonStyle(.bordered).controlSize(.small)
                if size.h >= 4 {
                    Text("Add your Google account in Mail (System Settings ▸ Internet Accounts) to see senders and subjects here.")
                        .font(.caption2).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 240)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// An envelope in a disc of the widget's color, with the unread count on it.
struct MailGlyph: View {
    var count: Int?
    var diameter: CGFloat
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(LinearGradient(colors: [theme.hue, theme.hue.mixed(with: .black, by: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "envelope.fill").font(.system(size: diameter * 0.38, weight: .semibold)).foregroundStyle(.white))
                .frame(width: diameter, height: diameter)
                .neonGlow(radius: 8)
            if let count, count > 0 {
                Text(count > 999 ? "999+" : "\(count)")
                    .font(.system(size: diameter * 0.2, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.hue)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(.white))
                    .offset(x: 6, y: -2)
            }
        }
    }
}

struct MailContent: View {
    let snapshot: MailSnapshot
    let size: WidgetSize
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    private var title: String { snapshot.isGmail ? "Gmail" : "Mail" }

    var body: some View {
        Group {
            if size == .small { small } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var accessory: AnyView {
        AnyView(Button(action: openInbox) {
            Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help(isBrowser ? "Open Gmail" : "Open Mail"))
    }

    private var isBrowser: Bool { if case .browser = snapshot.source { true } else { false } }
    private func openInbox() { isBrowser ? MailMonitor.openGmail() : MailMonitor.openMail() }

    // 2×2: the big count, and who wrote last.
    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            WidgetHeader(title: title, systemImage: "envelope") { accessory }
            Spacer(minLength: 0)
            Text("\(snapshot.unread)")
                .font(theme.hero(46, weight: .light))
                .foregroundStyle(snapshot.unread > 0 ? theme.ink : .secondary)
                .neonGlow(radius: 6)
                .minimumScaleFactor(0.5).lineLimit(1)
            Text(snapshot.unread == 0 ? "Inbox zero" : "unread")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let first = snapshot.messages.first {
                Text(first.senderName).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: openInbox)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: title, systemImage: "envelope") { accessory }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(snapshot.unread)")
                    .font(theme.hero(size.h >= 4 ? 40 : 30, weight: .light))
                    .foregroundStyle(snapshot.unread > 0 ? theme.ink : .secondary)
                    .neonGlow(radius: 6)
                Text(snapshot.unread == 0 ? "Inbox zero" : "unread")
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if snapshot.accounts.count > 1 && size.w >= 4 {
                    accountChips
                }
            }
            if snapshot.messages.isEmpty {
                emptyLine
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach(Array(stride(from: min(snapshot.messages.count, 7), through: 1, by: -1)), id: \.self) { limit in
                        rows(limit)
                    }
                }
            }
        }
    }

    private func rows(_ limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(snapshot.messages.prefix(limit)) { MailRow(message: $0, now: now) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var emptyLine: some View {
        if isBrowser {
            Text("Showing Gmail open in \(browserName). Add your Google account to Mail to see who wrote.")
                .font(.caption).foregroundStyle(.tertiary).lineLimit(3)
        } else if snapshot.unread == 0 {
            if size.h >= 4 {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 44, weight: .regular))
                        .foregroundStyle(theme.ink)
                        .neonGlow(radius: 8)
                    Text("You're all caught up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Label("You're all caught up", systemImage: "checkmark.seal")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var browserName: String { if case .browser(let b) = snapshot.source { b } else { "" } }

    private var accountChips: some View {
        HStack(spacing: 4) {
            ForEach(snapshot.accounts.filter { $0.unread > 0 }.prefix(3), id: \.name) { account in
                Text("\(account.name) \(account.unread)")
                    .font(.caption2.weight(.semibold)).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(theme.hue.opacity(0.18)))
            }
        }
    }
}

/// One unread message: a colored initial, who, what, and when.
struct MailRow: View {
    let message: MailMessage
    var now = Date()
    @State private var hovering = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button { MailMonitor.open(message) } label: {
            HStack(spacing: 8) {
                Text(String(message.senderName.first.map(String.init) ?? "?").uppercased())
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Self.color(for: message.senderName)))
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(message.senderName).font(.caption.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(MailRead.age(message.received, now: now))
                            .font(.caption2.monospacedDigit()).foregroundStyle(theme.ink)
                    }
                    Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(hovering ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    /// A steady color per sender, from a small soft palette.
    static func color(for name: String) -> Color {
        let palette = ["#FF6B4A", "#0A84FF", "#30D158", "#BF5AF2", "#FF9F0A", "#40C8E0", "#FF375F", "#5E5CE6"]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hex: palette[sum % palette.count])!
    }
}

extension MailSnapshot {
    /// Stand-in mail for the loading state and snapshots.
    static func sample(now: Date = Date()) -> MailSnapshot {
        func m(_ ago: Double, _ sender: String, _ subject: String) -> MailMessage {
            MailMessage(account: "Gmail", received: now.addingTimeInterval(-ago), messageID: "", sender: sender, subject: subject)
        }
        return MailSnapshot(source: .mailApp,
                            accounts: [MailAccount(name: "Gmail", server: "imap.gmail.com", unread: 12)],
                            messages: [
                                m(240, "Noa Levi <noa@example.com>", "Design review notes"),
                                m(3_000, "GitHub <noreply@github.com>", "[CleanSpace] Build passed on main"),
                                m(9_000, "Dana <dana@example.com>", "Friday dinner?"),
                                m(30_000, "Apple Developer <developer@apple.com>", "Your membership renews soon"),
                                m(90_000, "Spotify <no-reply@spotify.com>", "Your Daily Mix is ready"),
                                m(200_000, "Yossi <yossi@example.com>", "Photos from the trip"),
                            ])
    }
}

/// Edit Widget options.
struct MailOptions: View {
    let widgetID: UUID
    @EnvironmentObject private var home: HomeStore

    var body: some View {
        Toggle("Only Gmail accounts", isOn: Binding(get: { !home.boolBinding(widgetID, "allMail", default: false).wrappedValue },
                                                    set: { home.set(widgetID, "allMail", $0 ? "0" : "1") }))
        Text("Reads unread mail from Apple Mail while it's open. Add Gmail in System Settings ▸ Internet Accounts with Mail on. Without Mail, a Gmail tab in your browser shows the count.")
            .font(.caption).foregroundStyle(.secondary)
        Button("Open Internet Accounts…") { EventService.openInternetAccounts() }
    }
}
