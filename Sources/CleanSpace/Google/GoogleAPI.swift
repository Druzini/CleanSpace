import AppKit
import Foundation

/// Authorized JSON calls to Google's REST APIs.
@MainActor
enum GoogleAPI {
    static func request(_ url: String, method: String = "GET", json: Any? = nil) async throws -> Data {
        let token = try await GoogleAccount.shared.token()
        guard let u = URL(string: url) else { throw GoogleError.message("Bad URL") }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            Log.app.error("google api \(code) \(u.path, privacy: .public): \(body.prefix(300), privacy: .public)")
            throw GoogleError.http(code, body)
        }
        return data
    }

    static func get<T: Decodable>(_ url: String, as: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await request(url))
    }

    static func encode(_ s: String) -> String { GoogleAccount.formEncode(s) }
}

// MARK: - Gmail

enum GmailAPI {
    struct List: Decodable { var messages: [Ref]?; struct Ref: Decodable { var id: String; var threadId: String } }
    struct Label: Decodable { var messagesUnread: Int? }
    struct Threads: Decodable { var threads: [Ref]?; struct Ref: Decodable { var id: String } }
    struct Message: Decodable {
        var id: String
        var threadId: String
        var internalDate: String?
        var snippet: String?
        var payload: Payload?
        struct Payload: Decodable { var headers: [Header]? }
        struct Header: Decodable { var name: String; var value: String }

        func header(_ name: String) -> String {
            payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
        }
    }

    /// Unread Primary inbox count and the newest unread messages, as the Mail widget's snapshot.
    @MainActor
    static func snapshot(email: String) async throws -> MailSnapshot {
        let base = "https://gmail.googleapis.com/gmail/v1/users/me"
        let q = GoogleAPI.encode("is:unread in:inbox category:primary")
        // Count unread Primary conversations, like Gmail's own Primary tab, not the whole inbox.
        let threads = try await GoogleAPI.get("\(base)/threads?q=\(q)&maxResults=500&fields=threads/id", as: Threads.self)
        let list = try await GoogleAPI.get("\(base)/messages?q=\(q)&maxResults=\(WidgetFetch.limit)", as: List.self)
        // Up to 50 messages: fetched side by side rather than one after another.
        var messages: [MailMessage] = []
        try await withThrowingTaskGroup(of: Message.self) { group in
            for ref in list.messages ?? [] {
                group.addTask { @MainActor in
                    try await GoogleAPI.get("\(base)/messages/\(ref.id)?format=metadata&metadataHeaders=From&metadataHeaders=Subject",
                                            as: Message.self)
                }
            }
            for try await m in group { messages.append(mailMessage(m, account: email)) }
        }
        messages.sort { $0.received > $1.received }
        return MailSnapshot(source: .gmailAPI(email),
                            accounts: [MailAccount(name: email, server: "gmail.com", unread: threads.threads?.count ?? messages.count)],
                            messages: messages)
    }

    /// Gmail's snippet arrives HTML-escaped ("&#39;", "&amp;").
    static func plain(_ s: String) -> String {
        var out = s
        for (k, v) in [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func mailMessage(_ m: Message, account: String) -> MailMessage {
        let ms = Double(m.internalDate ?? "") ?? 0
        return MailMessage(account: account, received: Date(timeIntervalSince1970: ms / 1000), messageID: "",
                           sender: m.header("From"), subject: m.header("Subject"),
                           link: URL(string: "https://mail.google.com/mail/u/0/#inbox/\(m.threadId)"),
                           preview: Self.plain(m.snippet ?? ""))
    }
}

// MARK: - Tasks

struct GoogleTask: Identifiable, Hashable, Decodable {
    var id: String
    var title: String
    var status: String
    var due: String?
    var notes: String?

    var done: Bool { status == "completed" }
    /// Google keeps only the date of a due time (always midnight UTC).
    /// Google stores a task's due day as UTC midnight; read it as that day in local time,
    /// so it doesn't slip to the day before west of Greenwich.
    var dueDate: Date? {
        guard let utc = due.flatMap(GoogleAPIDates.parse) else { return nil }
        var gmt = Calendar(identifier: .gregorian)
        gmt.timeZone = TimeZone(identifier: "UTC")!
        return Calendar.current.date(from: gmt.dateComponents([.year, .month, .day], from: utc))
    }
}

enum TasksAPI {
    static let base = "https://tasks.googleapis.com/tasks/v1/lists/@default/tasks"
    struct List: Decodable { var items: [GoogleTask]? }

    @MainActor static func list() async throws -> [GoogleTask] {
        let all = try await GoogleAPI.get("\(base)?showCompleted=true&showHidden=true&maxResults=100", as: List.self).items ?? []
        return sorted(all)
    }

    /// Open tasks first (soonest due first, undated after), then the done ones.
    static func sorted(_ tasks: [GoogleTask]) -> [GoogleTask] {
        let titled = tasks.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
        let open = titled.filter { !$0.done }.sorted { a, b in
            switch (a.dueDate, b.dueDate) {
            case let (x?, y?): x < y
            case (_?, nil): true
            default: false
            }
        }
        return open + titled.filter(\.done)
    }

    @MainActor static func setDone(_ task: GoogleTask, _ done: Bool) async throws {
        let body: [String: Any] = done ? ["status": "completed"] : ["status": "needsAction", "completed": NSNull()]
        _ = try await GoogleAPI.request("\(base)/\(task.id)", method: "PATCH", json: body)
    }

    @MainActor static func add(_ title: String) async throws {
        _ = try await GoogleAPI.request(base, method: "POST", json: ["title": title])
    }
}

// MARK: - Drive

struct DriveFile: Identifiable, Hashable, Decodable {
    var id: String
    var name: String
    var mimeType: String
    var modifiedTime: String?
    var webViewLink: String?

    var modified: Date? { modifiedTime.flatMap(GoogleAPIDates.parse) }

    /// Docs, Sheets, Slides… as a short kind and its color.
    var kind: (name: String, hex: String, symbol: String) {
        switch mimeType {
        case "application/vnd.google-apps.document": ("Docs", "#1A73E8", "doc.text.fill")
        case "application/vnd.google-apps.spreadsheet": ("Sheets", "#188038", "tablecells.fill")
        case "application/vnd.google-apps.presentation": ("Slides", "#F9AB00", "rectangle.on.rectangle.angled.fill")
        case "application/vnd.google-apps.form": ("Forms", "#7248B9", "list.bullet.rectangle.fill")
        case "application/pdf": ("PDF", "#D93025", "doc.richtext.fill")
        case let m where m.hasPrefix("image/"): ("Image", "#E37400", "photo.fill")
        case let m where m.hasPrefix("video/"): ("Video", "#C5221F", "film.fill")
        default: ("File", "#5F6368", "doc.fill")
        }
    }
}

struct DriveStorage: Hashable {
    var used: Int64
    var limit: Int64?
    var fraction: Double { guard let limit, limit > 0 else { return 0 } ; return min(1, Double(used) / Double(limit)) }
}

enum DriveAPI {
    struct Files: Decodable { var files: [DriveFile]? }
    struct About: Decodable { var storageQuota: Quota; struct Quota: Decodable { var limit: String?; var usage: String? } }

    @MainActor static func recent() async throws -> [DriveFile] {
        let q = GoogleAPI.encode("trashed = false and mimeType != 'application/vnd.google-apps.folder'")
        let fields = GoogleAPI.encode("files(id,name,mimeType,modifiedTime,webViewLink)")
        return try await GoogleAPI.get(
            "https://www.googleapis.com/drive/v3/files?q=\(q)&orderBy=modifiedTime%20desc&pageSize=\(WidgetFetch.limit)&fields=\(fields)",
            as: Files.self).files ?? []
    }

    @MainActor static func storage() async throws -> DriveStorage {
        let a = try await GoogleAPI.get("https://www.googleapis.com/drive/v3/about?fields=storageQuota", as: About.self)
        return DriveStorage(used: Int64(a.storageQuota.usage ?? "") ?? 0, limit: a.storageQuota.limit.flatMap { Int64($0) })
    }
}

/// Google's RFC 3339 times, with or without milliseconds ("…00:00.000Z" or "…00:00Z").
enum GoogleAPIDates {
    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

// MARK: - Keep

/// A Google Keep note: a title and either text or a checklist.
struct KeepNote: Identifiable, Hashable, Decodable {
    var name: String
    var title: String?
    var body: Body?
    var updateTime: String?
    var trashed: Bool?

    struct Body: Hashable, Decodable {
        var text: Text?
        var list: List?
        struct Text: Hashable, Decodable { var text: String? }
        struct List: Hashable, Decodable { var listItems: [Item]? }
    }
    struct Item: Hashable, Decodable {
        var text: Body.Text?
        var checked: Bool?
        var childListItems: [Item]?
    }

    var id: String { name }
    var updated: Date? { updateTime.flatMap(GoogleAPIDates.parse) }
    var text: String { body?.text?.text ?? "" }
    var items: [(text: String, checked: Bool)] {
        (body?.list?.listItems ?? []).map { ($0.text?.text ?? "", $0.checked ?? false) }
    }
    /// keep.google.com opens a note by the id after "notes/".
    var link: URL? { URL(string: "https://keep.google.com/#NOTE/" + (name.split(separator: "/").last.map(String.init) ?? "")) }
}

enum KeepAPI {
    struct Page: Decodable { var notes: [KeepNote]?; var nextPageToken: String? }

    /// Notes not in the trash, most recently edited first.
    @MainActor static func notes() async throws -> [KeepNote] {
        let filter = GoogleAPI.encode("trashed = false")
        let page = try await GoogleAPI.get("https://keep.googleapis.com/v1/notes?pageSize=50&filter=\(filter)", as: Page.self)
        return sorted(page.notes ?? [])
    }

    static func sorted(_ notes: [KeepNote]) -> [KeepNote] {
        notes.filter { !($0.trashed ?? false) }
            .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }
}
