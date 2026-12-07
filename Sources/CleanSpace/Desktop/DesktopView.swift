import SwiftUI

/// The full-screen desktop surface. Wallpaper shows through; content sits on
/// native glass panels so it feels like part of macOS.
struct DesktopView: View {
    let isPrimaryDisplay: Bool

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            Color.black.opacity(settings.dimWallpaper)
                .ignoresSafeArea()

            if isPrimaryDisplay {
                VStack(spacing: 28) {
                    if settings.showClock { ClockHeader() }

                    HStack(alignment: .top, spacing: 20) {
                        WorkspacesPanel()
                            .frame(maxWidth: .infinity)
                        RecentsPanel()
                            .frame(maxWidth: .infinity)
                        InboxPanel()
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 1280)

                    Spacer()
                }
                .padding(.top, 64)
                .padding(.horizontal, 48)
            }
        }
    }
}

struct ClockHeader: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 4) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 84, weight: .thin, design: .rounded))
                    .monospacedDigit()
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text(greeting(for: context.date))
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        }
    }

    private func greeting(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Good night"
        }
    }
}

/// Shared glass panel chrome for desktop cards.
struct GlassPanel<Content: View>: View {
    let title: String
    let systemImage: String
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                Spacer()
                accessory
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.12))
        )
    }
}
