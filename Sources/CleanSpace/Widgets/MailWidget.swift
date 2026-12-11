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
    /// Where to open it when it didn't come from Mail (a Gmail web link).
    var link: URL? = nil
    /// The first line of the body, when the source gives it (the Gmail API does).
    var preview: String = ""

    /// "Noa Levi <noa@x.com>" → "Noa Levi"; a bare address stays as it is.
    var senderName: String { MailRead.displayName(sender) }

    /// Opens this message in Mail.
    var url: URL? {
        if let link { return link }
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
    /// The Gmail API, through the Google sign-in.
    case gmailAPI(String)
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
        if case .gmailAPI = source { return true }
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
        /// Signed in to Google, but the Gmail API answered with an error.
        case failed(String)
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
        if GoogleAccount.shared.isSignedIn {
            refreshFromGoogle()
            return
        }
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

    /// Signed in to Google: the Gmail API gives the real Primary inbox, no app needed.
    private func refreshFromGoogle() {
        busy = true
        let email: String
        if case .signedIn(let e) = GoogleAccount.shared.status { email = e } else { email = "Gmail" }
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let snap = try await GmailAPI.snapshot(email: email)
                if self.state != .ready(snap) { self.state = .ready(snap) }
            } catch {
                Log.mail.error("gmail api: \(error.localizedDescription, privacy: .public)")
                if case .ready = self.state { return }
                self.state = .failed(Self.explain(error))
            }
        }
    }

    /// A short reason a person can act on.
    nonisolated static func explain(_ error: Error) -> String {
        if case GoogleError.http(let code, let body) = error {
            if code == 403 && (body.contains("has not been used") || body.contains("is disabled")) {
                return "The Gmail API is off in your Google Cloud project"
            }
            if code == 401 || code == 403 { return "Google refused access (\(code))" }
            return "Gmail answered with error \(code)"
        }
        return (error as? URLError) != nil ? "No connection to Gmail" : error.localizedDescription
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

/// The three ways the Gmail widget can look; Small is always the hero card.
enum MailVariant: String, CaseIterable, Identifiable {
    case tiles, count, list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tiles: "Sender tiles"
        case .count: "Big count"
        case .list: "List"
        }
    }
}

struct MailWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var monitor = MailMonitor.shared
    @Environment(\.nativeLook) private var native

    var body: some View {
        let variant = MailVariant(rawValue: widget.string("variant")) ?? .tiles
        Group {
            switch monitor.state {
            case .loading:
                if native {
                    GmailNative(snapshot: .sample(), size: widget.size.design).redacted(reason: .placeholder)
                } else {
                    MailContent(snapshot: .sample(), size: widget.size.design, variant: variant).redacted(reason: .placeholder)
                }
            case .ready(let snapshot):
                if native {
                    GmailNative(snapshot: snapshot.filtered(gmailOnly: !widget.bool("allMail", false)), size: widget.size.design)
                } else {
                    MailContent(snapshot: snapshot.filtered(gmailOnly: !widget.bool("allMail", false)), size: widget.size.design, variant: variant)
                }
            case .closed:
                MailClosed(size: widget.size.design)
            case .failed(let message):
                VStack(alignment: .leading) {
                    StateHeader(brand: .gmail, title: "Gmail", symbol: "envelope.fill")
                    M3EmptyState(symbol: "exclamationmark.triangle.fill", title: message, actionTitle: "Try Again",
                                 action: { monitor.refresh() }, compact: widget.size.design == .small.design)
                }
            case .denied:
                VStack(alignment: .leading) {
                    StateHeader(brand: .gmail, title: "Gmail", symbol: "envelope.fill")
                    M3EmptyState(symbol: "lock.fill", title: "Allow CleanSpace to read Mail", actionTitle: "Open Settings",
                                 action: MailMonitor.openAutomationSettings, compact: widget.size.design == .small.design)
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
    @Environment(\.widgetTheme) private var theme
    @ObservedObject private var account = GoogleAccount.shared
    @EnvironmentObject private var state: AppState
    @Environment(\.nativeLook) private var native
    private var hasMail: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: MailMonitor.mailID) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StateHeader(brand: .gmail, title: "Gmail", symbol: "envelope.fill")
            VStack(spacing: 10) {
                if size.h >= 4 && !native {
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: size.h >= 4 ? 30 : 18, weight: .bold))
                    .foregroundStyle(theme.m3.onTertiaryContainer)
                    .frame(width: size.h >= 4 ? 92 : 52, height: size.h >= 4 ? 92 : 52)
                    .background(ExpressiveShape(kind: .clover).fill(theme.m3.tertiaryContainer))
                }
                if size != .small.design {
                    Text("Sign in with Google to see your Primary inbox")
                        .font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
                if native {
                    HStack(spacing: 6) {
                        NativeButton(title: size == .small.design ? "Sign in" : "Sign in with Google") { signIn() }
                        if size != .small.design && hasMail { NativeButton(title: "Mail", filled: false, action: MailMonitor.openMail) }
                    }
                } else {
                HStack(spacing: 6) {
                    // The best source: the Gmail API through the Google sign-in.
                    M3Button(title: "Sign in with Google", symbol: "person.crop.circle", filled: true) {
                        if account.status == .notConfigured { SettingsRouter.shared.pane = .account; state.openSettings() } else { account.signIn() }
                    }
                    if size != .small.design && hasMail { M3Button(title: "Mail", symbol: "envelope", action: MailMonitor.openMail) }
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func signIn() {
        if account.status == .notConfigured { SettingsRouter.shared.pane = .account; state.openSettings() } else { account.signIn() }
    }
}

struct MailContent: View {
    let snapshot: MailSnapshot
    let size: WidgetSize
    var variant: MailVariant = .tiles
    var now = Date()
    @Environment(\.widgetTheme) private var theme

    @Environment(\.cardHasBand) private var hasBand
    private var title: String { snapshot.isGmail ? "Gmail" : "Mail" }
    private var isBrowser: Bool { if case .browser = snapshot.source { true } else { false } }
    private var browserName: String { if case .browser(let b) = snapshot.source { b } else { "" } }
    private func openInbox() { snapshot.source == .mailApp ? MailMonitor.openMail() : MailMonitor.openGmail() }
    private var large: Bool { size.h >= 4 }

    var body: some View {
        Group {
            if size.w <= 2 && size.h <= 2 {
                hero
            } else if snapshot.messages.isEmpty {
                quiet
            } else {
                switch variant {
                case .tiles: tiles
                case .count: count
                case .list: list
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        M3Header(title: title, symbol: "envelope.fill") {
            if snapshot.unread > 0 { M3Chip(text: "\(snapshot.unread > 99 ? "99+" : String(snapshot.unread)) new") }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: openInbox)
    }

    // Small: the count in a sunny cookie on the scheme's strong color.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            M3Header(title: title, symbol: "envelope.fill") {
                // A small band has room for the name only.
                if !hasBand { HStack(spacing: -7) {
                    ForEach(snapshot.messages.prefix(3)) { m in
                        M3Token(text: m.initial, index: stableIndex(m.senderName), size: 22)
                    }
                } }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                M3CookieNumber(text: snapshot.unread > 999 ? "999+" : "\(snapshot.unread)", size: 82, kind: .sunny)
                Spacer(minLength: 0)
                Text(snapshot.unread == 0 ? "All read" : "new")
                    .font(theme.type.label(13)).foregroundStyle(theme.m3.onSurfaceVariant)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: openInbox)
    }

    // No messages to show: inbox zero, or only a count from a browser tab.
    private var quiet: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            let narrow = size.w <= 2
            let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                M3CookieNumber(text: "\(snapshot.unread)", size: large ? 120 : 84, kind: snapshot.unread == 0 ? .clover : .cookie9)
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.unread == 0 ? "You're all caught up" : "unread")
                        .font(theme.type.label(15)).foregroundStyle(theme.m3.onSurface)
                    if isBrowser {
                        Text("From Gmail in \(browserName). Add your Google account to Mail to see who wrote.")
                            .font(theme.type.body(12)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(3)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // A: each email its own tonal tile, the tiles one connected group.
    private var tiles: some View {
        let shown = Array(snapshot.messages.prefix(large ? 4 : 2))
        return VStack(alignment: .leading, spacing: 10) {
            header
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(0..<(shown.count + 1) / 2, id: \.self) { r in
                    GridRow {
                        ForEach(r * 2..<min(r * 2 + 2, shown.count), id: \.self) { i in
                            tile(shown[i], corners: .grid(i, count: shown.count))
                        }
                    }
                }
            }
            if large {
                HStack(spacing: 6) {
                    HStack(spacing: -6) {
                        ForEach(snapshot.messages.dropFirst(4).prefix(3)) { m in
                            M3Token(text: m.initial, index: stableIndex(m.senderName), size: 22)
                        }
                    }
                    if snapshot.unread > 4 {
                        Text("+\(snapshot.unread - 4) more").font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                    }
                    Spacer()
                    M3Button(title: "Open", symbol: "arrow.up.right", action: openInbox)
                }
            }
        }
    }

    private func tile(_ m: MailMessage, corners: RectangleCornerRadii) -> some View {
        let index = stableIndex(m.senderName)
        let family = theme.m3.family(index)
        return Button { MailMonitor.open(m) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    M3Token(text: m.initial, index: index, size: 26, inverted: true)
                    Spacer(minLength: 0)
                    Text(MailRead.age(m.received, now: now)).font(theme.type.label(11)).foregroundStyle(family.on.opacity(0.75))
                }
                Text(m.senderName).font(theme.type.label(13, .bold)).foregroundStyle(family.on).lineLimit(1)
                Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                    .font(theme.type.body(12)).foregroundStyle(family.on.opacity(0.8)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(UnevenRoundedRectangle(cornerRadii: corners, style: .continuous).fill(family.container))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // B: the number is the hero, in a cookie; the newest emails beneath.
    private var count: some View {
        Group {
            if large {
                VStack(alignment: .leading, spacing: 12) {
                    M3Header(title: title, symbol: "envelope.fill")
                    HStack(spacing: 14) {
                        M3CookieNumber(text: "\(snapshot.unread)", size: 128)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("unread").font(theme.type.label(16)).foregroundStyle(theme.m3.onSurface)
                            if let first = snapshot.messages.first {
                                Text("Newest from \(first.senderName)").font(theme.type.body(12))
                                    .foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(2)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 4) {
                        ForEach(snapshot.messages.prefix(2)) { messageCard($0) }
                    }
                }
            } else {
                HStack(spacing: 14) {
                    M3CookieNumber(text: "\(snapshot.unread)", size: 112)
                    VStack(alignment: .leading, spacing: 8) {
                        M3Header(title: title, symbol: "envelope.fill")
                        Spacer(minLength: 0)
                        if let first = snapshot.messages.first { messageCard(first) }
                    }
                }
            }
        }
    }

    private func messageCard(_ m: MailMessage) -> some View {
        Button { MailMonitor.open(m) } label: {
            HStack(spacing: 10) {
                M3Token(text: m.initial, index: stableIndex(m.senderName), size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.senderName).font(theme.type.label(13, .bold)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                    Text(m.subject).font(theme.type.body(12)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(MailRead.age(m.received, now: now)).font(theme.type.label(11)).foregroundStyle(theme.m3.primary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.m3.surfaceContainerHighest))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // C: a connected list, as many as fit.
    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ViewThatFits(in: .vertical) {
                ForEach(Array(stride(from: min(snapshot.messages.count, 7), through: 1, by: -1)), id: \.self) { limit in
                    rows(Array(snapshot.messages.prefix(limit)))
                }
            }
        }
    }

    private func rows(_ shown: [MailMessage]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                Button { MailMonitor.open(m) } label: {
                    HStack(spacing: 9) {
                        M3Token(text: m.initial, index: stableIndex(m.senderName), size: 24)
                        Text(m.senderName).font(theme.type.label(13, .bold)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                        Text(m.subject).font(theme.type.body(12)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(MailRead.age(m.received, now: now)).font(theme.type.label(11)).foregroundStyle(theme.m3.primary)
                    }
                    .m3Row(first: i == 0, last: i == shown.count - 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private extension MailMessage {
    var initial: String { senderName.first.map { String($0).uppercased() } ?? "?" }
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
        Picker("Layout", selection: home.binding(widgetID, "variant", default: "tiles")) {
            ForEach(MailVariant.allCases) { Text($0.title).tag($0.rawValue) }
        }
        Text("The Small size always shows the count.").font(.caption).foregroundStyle(.secondary)
        Toggle("Only Gmail accounts", isOn: Binding(get: { !home.boolBinding(widgetID, "allMail", default: false).wrappedValue },
                                                    set: { home.set(widgetID, "allMail", $0 ? "0" : "1") }))
        Text("Reads unread mail from Apple Mail while it's open. Add Gmail in System Settings ▸ Internet Accounts with Mail on. Without Mail, a Gmail tab in your browser shows the count.")
            .font(.caption).foregroundStyle(.secondary)
        Button("Open Internet Accounts…") { EventService.openInternetAccounts() }
    }
}
