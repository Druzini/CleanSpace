import Foundation
import SwiftUI
import Testing
@testable import CleanSpace

struct GoogleAuthTests {
    @Test func readsDownloadedClientJSON() throws {
        let json = #"{"installed":{"client_id":"abc.apps.googleusercontent.com","client_secret":"shh","redirect_uris":["http://localhost"]}}"#
        let c = try GoogleAccount.client(fromJSON: Data(json.utf8))
        #expect(c.id == "abc.apps.googleusercontent.com")
        #expect(c.secret == "shh")
        #expect(throws: GoogleError.self) { try GoogleAccount.client(fromJSON: Data(#"{"foo":1}"#.utf8)) }
    }

    @Test func redirectQueryIsParsed() {
        let q = GoogleAccount.query(fromRequestLine: "GET /?state=abc&code=4%2F0Ab-xyz&scope=email HTTP/1.1")
        #expect(q["state"] == "abc")
        #expect(q["code"] == "4/0Ab-xyz")
        #expect(GoogleAccount.query(fromRequestLine: "GET /favicon.ico HTTP/1.1")["code"] == nil)
        #expect(GoogleAccount.query(fromRequestLine: "").isEmpty)
    }

    @Test func emailComesFromIDTokenPayload() {
        let payload = Data(#"{"email":"me@example.com","sub":"1"}"#.utf8).base64URL
        #expect(GoogleAccount.email(fromIDToken: "head.\(payload).sig") == "me@example.com")
        #expect(GoogleAccount.email(fromIDToken: nil) == nil)
        #expect(GoogleAccount.email(fromIDToken: "garbage") == nil)
    }

    @Test func pkceValuesAreURLSafe() {
        let v = GoogleAccount.randomURLSafe(64)
        #expect(v.count >= 43)
        #expect(!v.contains("+") && !v.contains("/") && !v.contains("="))
        #expect(GoogleAccount.formEncode("a b/c&d") == "a%20b%2Fc%26d")
    }
}

struct GoogleDataTests {
    @Test func readsKeepNotesNewestFirst() throws {
        let json = #"""
        {"notes":[
          {"name":"notes/a","title":"Old","body":{"text":{"text":"hello"}},"updateTime":"2026-01-01T10:00:00.000Z"},
          {"name":"notes/b","title":"List","body":{"list":{"listItems":[{"text":{"text":"Milk"},"checked":true},{"text":{"text":"Eggs"}}]}},"updateTime":"2026-03-01T10:00:00Z"},
          {"name":"notes/c","title":"Gone","trashed":true,"updateTime":"2026-04-01T10:00:00Z"}
        ]}
        """#
        let page = try JSONDecoder().decode(KeepAPI.Page.self, from: Data(json.utf8))
        let notes = KeepAPI.sorted(page.notes ?? [])
        #expect(notes.map(\.title) == ["List", "Old"])
        #expect(notes[0].items.map(\.text) == ["Milk", "Eggs"])
        #expect(notes[0].items[0].checked)
        #expect(notes[1].text == "hello")
        #expect(notes[0].link?.absoluteString == "https://keep.google.com/#NOTE/b")
    }

    @Test func dueDayIsTheSameDayInLocalTime() {
        let t = GoogleTask(id: "1", title: "x", status: "needsAction", due: "2026-12-13T00:00:00.000Z")
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour], from: t.dueDate!)
        #expect(c.year == 2026 && c.month == 12 && c.day == 13 && c.hour == 0)
    }

    @Test func openTasksComeFirstSoonestDueFirst() {
        let tasks = [
            GoogleTask(id: "a", title: "Done one", status: "completed"),
            GoogleTask(id: "b", title: "No date", status: "needsAction"),
            GoogleTask(id: "c", title: "Later", status: "needsAction", due: "2026-12-20T00:00:00.000Z"),
            GoogleTask(id: "d", title: "Sooner", status: "needsAction", due: "2026-12-10T00:00:00Z"),
            GoogleTask(id: "e", title: "  ", status: "needsAction"),
        ]
        #expect(TasksAPI.sorted(tasks).map(\.id) == ["d", "c", "b", "a"])
    }

    @Test func gmailMessageMapsToMailMessage() throws {
        let json = #"""
        {"id":"m1","threadId":"t9","internalDate":"1765000000000",
         "payload":{"headers":[{"name":"From","value":"Noa Levi <noa@x.com>"},{"name":"subject","value":"Hi"}]}}
        """#
        let m = try JSONDecoder().decode(GmailAPI.Message.self, from: Data(json.utf8))
        let mail = GmailAPI.mailMessage(m, account: "me@gmail.com")
        #expect(mail.senderName == "Noa Levi")
        #expect(mail.subject == "Hi")
        #expect(mail.received == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(mail.url?.absoluteString == "https://mail.google.com/mail/u/0/#inbox/t9")
    }

    @Test func gmailAPISnapshotCountsAsGmail() {
        let s = MailSnapshot(source: .gmailAPI("me@gmail.com"), accounts: [MailAccount(name: "me@gmail.com", server: "gmail.com", unread: 3)])
        #expect(s.isGmail)
        #expect(s.unread == 3)
    }

    @Test func driveKindsAndStorage() {
        #expect(DriveFile(id: "1", name: "x", mimeType: "application/vnd.google-apps.spreadsheet").kind.name == "Sheets")
        #expect(DriveFile(id: "2", name: "x", mimeType: "image/png").kind.name == "Image")
        #expect(DriveStorage(used: 50, limit: 200).fraction == 0.25)
        #expect(DriveStorage(used: 50, limit: nil).fraction == 0)
    }
}

struct CardPaletteTests {
    @Test func inkReadsOnEveryBand() {
        // Lime and sand bands take dark ink; deep colors take white.
        #expect(CardPalette.onBand(Color(hex: "#B6F23C")!) != .white)
        #expect(CardPalette.onBand(Color(hex: "#E9D9A8")!) != .white)
        #expect(CardPalette.onBand(Color(hex: "#D93025")!) == .white)
        #expect(CardPalette.onBand(Color(hex: "#1A73E8")!) == .white)
    }

    @MainActor @Test func everyStyleGivesEveryWidgetABand() {
        for style in StylePresets.all {
            let p = CardPalette.forStyle(style)
            for kind in WidgetKind.allCases { _ = p.band(kind) }
            #expect(p.isDark == ["focus", "media", "gaming"].contains(style.id), "\(style.id)")
        }
    }
}
