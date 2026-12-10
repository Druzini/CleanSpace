import SwiftUI

/// The app-band card's colors for one desktop style: each widget gets a band in
/// its app's color, a body tinted from it, and text that reads on both.
/// One card design for every style; only this palette changes.
struct CardPalette {
    var isDark: Bool
    /// Band color per widget kind.
    var band: (WidgetKind) -> Color
    /// Body fill under the band.
    var body: (Color) -> Color

    /// Ink on the band: white on deep colors, near-black on light ones (lime, sand).
    static func onBand(_ band: Color) -> Color {
        band.luminance > 0.55 ? Color(hex: "#1B1A17")! : .white
    }

    /// Whether a built-in style's cards are dark; nil for custom styles, whose
    /// cards follow the look and the wallpaper.
    static func surfaceIsDark(styleID: String) -> Bool? {
        switch styleID {
        case "work", "minimal": false
        case "focus", "media", "gaming": true
        default: nil
        }
    }

    @MainActor
    static func forStyle(_ style: Style) -> CardPalette {
        switch style.id {
        case "work": return work
        case "focus": return dark(body: "#1F2D26",
                                  bands: ["#3E6B55", "#5B8A72", "#2F5D50", "#7A9A6E", "#4F7A68", "#355C4B"],
                                  notes: "#C9B98F")
        case "media": return dark(body: "#2A2238",
                                  bands: ["#E8775A", "#C7383F", "#B0417A", "#6A4FB3", "#2E8C8C", "#8A5CC2", "#F2B66D"],
                                  notes: "#F2B66D")
        case "gaming": return dark(body: "#1B1F24",
                                   bands: ["#B6F23C", "#22D3EE", "#7C5CFF", "#FF7A1A", "#5865F2", "#9146FF", "#F5B82E"],
                                   notes: "#F5B82E")
        case "minimal": return minimal
        default:
            // Custom styles: bands from the wallpaper's color, surfaces follow the look.
            let dark = LookTokens(style: style).scheme == .dark
            let seed = style.seed
            let band = MaterialScheme.tone(MaterialScheme.hue(of: seed), 0.55, dark ? 42 : 46)
            return CardPalette(isDark: dark, band: { _ in band },
                               body: { $0.mixed(with: dark ? Color(hex: "#151517")! : .white, by: dark ? 0.84 : 0.88) })
        }
    }

    /// Google-first daylight: every band is the app's own color.
    static let work = CardPalette(isDark: false, band: { kind in
        let hex = switch kind {
        case .mail: "#D93025"
        case .tasks: "#3949AB"
        case .drive: "#188038"
        case .keep: "#F9AB00"
        case .calendar: "#1A73E8"
        case .todo: "#3949AB"
        case .reminders: "#5E35B1"
        case .notes: "#F9AB00"
        case .weather: "#0B8BD9"
        case .clock: "#3C4043"
        case .system: "#00796B"
        case .workspaces: "#8E5A2B"
        case .recents: "#C2185B"
        case .inbox: "#188038"
        case .pomodoro: "#E8710A"
        case .nowPlaying: "#1E8E3E"
        case .games: "#6A3FB5"
        }
        return Color(hex: hex)!
    }, body: { $0.mixed(with: .white, by: 0.88) })

    /// Alabaster and sand: the same card with the color turned down.
    static let minimal = CardPalette(isDark: false, band: { kind in
        let hex = switch kind {
        case .notes: "#E9D9A8"
        case .clock, .pomodoro: "#D9CBB5"
        case .weather, .system: "#E7DFD2"
        case .todo, .reminders, .tasks: "#A9B5A0"
        case .calendar, .mail: "#BDB6AA"
        case .nowPlaying, .games: "#C9A98A"
        case .workspaces, .recents, .inbox, .drive, .keep: "#9FA9B5"
        }
        return Color(hex: hex)!
    }, body: { _ in Color(hex: "#FBFAF7")! })

    /// A dark style: bands taken in turn from the style's set, one shared body color.
    static func dark(body: String, bands: [String], notes: String) -> CardPalette {
        let fill = Color(hex: body)!
        return CardPalette(isDark: true, band: { kind in
            if kind == .notes { return Color(hex: notes)! }
            let i = WidgetKind.allCases.firstIndex(of: kind) ?? 0
            return Color(hex: bands[i % bands.count])!
        }, body: { _ in fill })
    }
}

extension Color {
    /// Relative luminance (0 black … 1 white), for picking ink that reads.
    var luminance: Double {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        func lin(_ v: CGFloat) -> Double {
            let v = Double(v)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
}

// MARK: - Band content from inside the widget

/// What the widget puts on its band: a title (instead of the widget's name) and
/// a trailing view (a count, the main action). Set by `M3Header` when the card has a band.
struct BandInfo {
    var title: String?
    var trailing: AnyView?
}

struct BandInfoKey: PreferenceKey {
    static let defaultValue: BandInfo? = nil
    /// The first header wins; later ones are section headers and stay out of the band.
    static func reduce(value: inout BandInfo?, nextValue: () -> BandInfo?) {
        if value == nil { value = nextValue() }
    }
}

private struct CardHasBandKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside an app-band card: the widget's header moves onto the band.
    var cardHasBand: Bool {
        get { self[CardHasBandKey.self] }
        set { self[CardHasBandKey.self] = newValue }
    }
}

/// The colored band across the top of a widget: icon tile, title, and the
/// widget's own trailing content (count or main action).
struct CardBand: View {
    let kind: WidgetKind
    let color: Color
    let height: CGFloat
    let info: BandInfo?
    let theme: WidgetTheme

    var body: some View {
        let ink = CardPalette.onBand(color)
        let tile = height >= 56 ? 38.0 : 30.0
        HStack(spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.system(size: tile * 0.45, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: tile, height: tile)
                .background(RoundedRectangle(cornerRadius: tile * 0.32, style: .continuous)
                    .fill(ink == .white ? Color.white : Color(hex: "#1B1A17")!))
            Text(info?.title ?? kind.title)
                .font(.system(size: height >= 56 ? 16 : 14, weight: .semibold, design: theme.font))
                .foregroundStyle(ink)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if let trailing = info?.trailing {
                trailing
                    .environment(\.widgetTheme, bandTheme(ink: ink))
                    .environment(\.colorScheme, ink == .white ? .dark : .light)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(color)
    }

    /// Chips and buttons on the band: filled with the band's ink, text in the band color.
    private func bandTheme(ink: Color) -> WidgetTheme {
        var t = theme
        var s = t.m3
        s.primary = ink
        s.onPrimary = color
        s.primaryContainer = ink.opacity(0.22)
        s.onPrimaryContainer = ink
        s.secondaryContainer = ink.opacity(0.2)
        s.onSecondaryContainer = ink
        s.onSurface = ink
        s.onSurfaceVariant = ink.opacity(0.8)
        t.m3 = s
        t.hue = ink
        return t
    }
}
