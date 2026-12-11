import AppKit
import SwiftUI
import Testing
@testable import CleanSpace

@MainActor
struct WidgetContentTests {
    @Test func shapeFollowsTheProportions() {
        #expect(WidgetShape.of(WidgetSize(w: 12, h: 4)) == .wide)
        #expect(WidgetShape.of(WidgetSize(w: 4, h: 8)) == .tall)
        #expect(WidgetShape.of(WidgetSize(w: 7, h: 6)) == .square)
    }

    @Test func gridListsAddColumnsWithWidth() {
        #expect(GridFill.columns(width: 168, minItem: 140) == 1)
        #expect(GridFill.columns(width: 536, minItem: 140) == 3)
    }

    static func messages(_ n: Int) -> MailSnapshot {
        let now = Date()
        let ms = (0..<n).map { i in
            MailMessage(account: "Gmail", received: now.addingTimeInterval(Double(-i * 600)),
                        messageID: "\(i)", sender: "Sender \(i) <s\(i)@example.com>", subject: "Subject \(i)")
        }
        return MailSnapshot(source: .mailApp, accounts: [MailAccount(name: "Gmail", server: "imap.gmail.com", unread: n)], messages: ms)
    }

    /// Lays a view out at a widget's real size so its body runs.
    static func layOut<V: View>(_ view: V, size: CGSize) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
    }

    @Test func mailShowsEveryFetchedMessage() {
        FillingListProbe.lastCount = 0
        let metrics = HomeGridMetrics(size: CGSize(width: 1728, height: 1117), style: StylePresets.all[0])
        let size = WidgetSize(w: 8, h: 16)
        let frame = metrics.frame(CellRect(col: 0, row: 0, w: size.w, h: size.h)).size
        Self.layOut(GmailNative(snapshot: Self.messages(30), size: size.design), size: frame)
        #expect(FillingListProbe.lastCount == 30)
    }

    @Test func fetchersAskForFifty() {
        #expect(WidgetFetch.limit == 50)
        #expect(MailScript.read.contains("if n > \(WidgetFetch.limit) then set n to \(WidgetFetch.limit)"))
    }
}
