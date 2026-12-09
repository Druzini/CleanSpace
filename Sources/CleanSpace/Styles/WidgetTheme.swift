import AppKit
import CoreImage
import SwiftUI

// MARK: - Signature colors

extension WidgetKind {
    /// Each widget's own color, so a screen of widgets reads at a glance.
    /// The style decides how loud it is (a glow, a wash, neon light).
    var signature: Color {
        switch self {
        case .clock: Color(hex: "#FF9F0A")!
        case .weather: Color(hex: "#0A84FF")!
        case .calendar: Color(hex: "#FF453A")!
        case .reminders: Color(hex: "#5E5CE6")!
        case .system: Color(hex: "#40C8E0")!
        case .notes: Color(hex: "#FFD60A")!
        case .todo: Color(hex: "#30D158")!
        case .workspaces: Color(hex: "#D4A15A")!
        case .recents: Color(hex: "#FF6482")!
        case .inbox: Color(hex: "#63E6BE")!
        case .pomodoro: Color(hex: "#FF6B4A")!
        case .nowPlaying: Color(hex: "#FF2D55")!
        case .games: Color(hex: "#BF5AF2")!
        case .mail: Color(hex: "#EA4335")!
        case .tasks: Color(hex: "#3949AB")!
        case .drive: Color(hex: "#188038")!
        case .keep: Color(hex: "#F9AB00")!
        }
    }
}

// MARK: - Theme

/// What a widget needs to know to draw itself in the active style: the look,
/// its own color, whether its surface is light, and the style's font.
struct WidgetTheme {
    var look: WidgetLook = .frost
    var hue: Color = .accentColor
    var isLight = false
    var font: Font.Design = .default
    /// A full-bleed picture or color behind the widget (Weather's sky, album art).
    var hasBackdrop = false
    /// Material color roles for this widget, from the style's wallpaper (or the widget's own color).
    var m3 = MaterialScheme(seed: .blue, dark: true)

    var isNeon: Bool { look == .neon }

    /// The color for text and small marks: the scheme's primary, which is already
    /// dark on light surfaces and light on dark ones.
    var ink: Color { hasBackdrop ? hue : m3.primary }

    /// Big numbers and titles, in the style's font.
    func hero(_ size: CGFloat, weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: font).monospacedDigit()
    }
}

private struct WidgetThemeKey: EnvironmentKey {
    static let defaultValue = WidgetTheme()
}

extension EnvironmentValues {
    var widgetTheme: WidgetTheme {
        get { self[WidgetThemeKey.self] }
        set { self[WidgetThemeKey.self] = newValue }
    }
}

extension Color {
    /// This color blended toward another; used to darken signature colors on light surfaces.
    func mixed(with other: Color, by fraction: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .gray
        return Color(a.blended(withFraction: fraction, of: b) ?? a)
    }
}

/// Neon light around big text and marks in the Neon look; nothing elsewhere.
struct NeonGlow: ViewModifier {
    @Environment(\.widgetTheme) private var theme
    var color: Color?
    var radius: CGFloat = 6

    func body(content: Content) -> some View {
        if theme.isNeon {
            content
                .shadow(color: (color ?? theme.hue).opacity(0.9), radius: radius / 2)
                .shadow(color: (color ?? theme.hue).opacity(0.6), radius: radius)
        } else {
            content
        }
    }
}

extension View {
    func neonGlow(_ color: Color? = nil, radius: CGFloat = 6) -> some View {
        modifier(NeonGlow(color: color, radius: radius))
    }

    /// Paints a full-bleed backdrop behind this widget's card.
    func widgetBackdrop(_ backdrop: WidgetBackdrop?) -> some View {
        preference(key: WidgetBackdropKey.self, value: backdrop)
    }
}

// MARK: - Backdrop

/// A picture behind the whole card, set by the widget from inside.
struct WidgetBackdrop: Equatable {
    var id: String
    var colors: [Color] = []
    var image: NSImage?

    static func == (a: WidgetBackdrop, b: WidgetBackdrop) -> Bool { a.id == b.id }

    static func gradient(_ id: String, _ colors: [Color]) -> WidgetBackdrop { .init(id: id, colors: colors) }
    /// A cover shrunk to a few pixels: stretched back up it becomes a soft color
    /// field with the cover's colors, and none of its shapes or text.
    static func picture(_ id: String, _ image: NSImage, tint: Color) -> WidgetBackdrop {
        .init(id: id, colors: [tint], image: tiny(image))
    }

    private static func tiny(_ image: NSImage) -> NSImage {
        let side: CGFloat = 64
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let input = CIImage(cgImage: cg)
        let scaled = input.transformed(by: CGAffineTransform(scaleX: side / input.extent.width, y: side / input.extent.height))
        let blurred = scaled.clampedToExtent().applyingGaussianBlur(sigma: 14)
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        guard let out = CIContext().createCGImage(blurred, from: blurred.extent) else { return image }
        return NSImage(cgImage: out, size: NSSize(width: side, height: side))
    }
}

struct WidgetBackdropKey: PreferenceKey {
    static let defaultValue: WidgetBackdrop? = nil
    static func reduce(value: inout WidgetBackdrop?, nextValue: () -> WidgetBackdrop?) {
        value = nextValue() ?? value
    }
}

struct BackdropView: View {
    let backdrop: WidgetBackdrop
    let look: WidgetLook

    var body: some View {
        ZStack {
            if let image = backdrop.image {
                // Album art: blown up and blurred into a color field.
                (backdrop.colors.first ?? .black)
                Image(nsImage: image).resizable().interpolation(.high).saturation(1.25)
            } else {
                LinearGradient(colors: backdrop.colors, startPoint: .top, endPoint: .bottom)
            }
            // Keeps white text readable on bright skies and covers.
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(look == .neon ? 0.55 : 0.28)],
                           startPoint: .top, endPoint: .bottom)
            if look == .neon { Color.black.opacity(0.35) }
        }
    }
}

// MARK: - Surface

/// The card fill for widgets: the style's material plus the widget's color.
struct WidgetSurface<S: InsettableShape>: View {
    let look: WidgetLook
    let hue: Color
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let light = scheme == .light
        ZStack {
            switch look {
            case .glass:
                shape.fill(.ultraThinMaterial)
                shape.fill(glow(light ? 0.20 : 0.30))
            case .frost:
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.white.opacity(light ? 0.28 : 0.10))
                shape.fill(glow(light ? 0.18 : 0.26))
            case .dark:
                shape.fill(Color.black.opacity(0.58))
                shape.fill(LinearGradient(colors: [hue.opacity(0.34), hue.opacity(0.05)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            case .light:
                shape.fill(Color.white.opacity(0.84))
                shape.fill(glow(0.13))
            case .neon:
                shape.fill(Color.black.opacity(0.8))
                shape.fill(glow(0.18))
            }
        }
    }

    /// Light pooling in from the top-left corner, with a faint echo bottom-right.
    private func glow(_ strength: Double) -> some ShapeStyle {
        EllipticalGradient(colors: [hue.opacity(strength), hue.opacity(strength * 0.35), .clear],
                           center: .topLeading, startRadiusFraction: 0, endRadiusFraction: 1.05)
    }
}

struct WidgetBorder<S: InsettableShape>: View {
    let look: WidgetLook
    let hue: Color
    let shape: S
    var hasBackdrop = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch look {
        case .neon:
            shape.strokeBorder(hue.opacity(0.9), lineWidth: 1.3)
        case .light where !hasBackdrop:
            shape.strokeBorder(LinearGradient(colors: [hue.opacity(0.35), .black.opacity(0.05)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        default:
            // A lit edge: brightest where the glow is.
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(scheme == .light ? 0.7 : 0.38),
                                                       hue.opacity(0.25), Color.white.opacity(0.08)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }
    }
}
