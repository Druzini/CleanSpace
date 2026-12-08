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

struct WidgetHeader<Accessory: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var accessory: Accessory

    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.ink)
                .neonGlow(radius: 4)
            Text(title)
                .font(Typo.header)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            accessory
        }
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
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(theme.ink.opacity(0.85))
                .neonGlow(radius: 5)
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
