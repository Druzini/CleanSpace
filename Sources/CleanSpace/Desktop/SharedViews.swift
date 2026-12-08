import SwiftUI

/// Title row + content for widget bodies. The card around it comes from WidgetCard.
struct GlassPanel<Content: View>: View {
    let title: String
    let systemImage: String
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: title, systemImage: systemImage) { accessory }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The widget title row, in the Material kit's look (see `M3Header`).
struct WidgetHeader<Accessory: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        M3Header(title: title, symbol: systemImage) { accessory }
    }
}

extension WidgetHeader where Accessory == EmptyView {
    init(title: String, systemImage: String) {
        self.init(title: title, systemImage: systemImage) { EmptyView() }
    }
}

/// The one way a widget says "nothing here yet": a quiet symbol, a short line
/// and at most one action. Centered, and it shrinks to fit small widgets.
struct WidgetEmptyState: View {
    let symbol: String
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        M3EmptyState(symbol: symbol, title: title, actionTitle: actionTitle, action: action)
    }
}
