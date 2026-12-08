import SwiftUI
import AppKit

/// Material 3 color roles from one seed color, in the spirit of Google's dynamic
/// color: every surface and accent is a tone of the seed's hue (or a neighbor hue),
/// so a whole desktop shares one palette taken from its wallpaper.
struct MaterialScheme: Hashable {
    var isDark: Bool
    var primary, onPrimary, primaryContainer, onPrimaryContainer: Color
    var secondary, secondaryContainer, onSecondaryContainer: Color
    var tertiary, tertiaryContainer, onTertiaryContainer: Color
    var surface, surfaceContainer, surfaceContainerHigh, surfaceContainerHighest: Color
    var onSurface, onSurfaceVariant, outlineVariant: Color

    /// A tone (0 black … 100 white) of a hue at a chroma, via HSL with the
    /// saturation eased toward the ends so light and dark tones stay clean.
    static func tone(_ hue: Double, _ chroma: Double, _ tone: Double) -> Color {
        let l = tone / 100
        let edge = 1 - pow(abs(2 * l - 1), 3)  // less saturation near black and white
        let s = min(1, chroma * edge)
        let c = (1 - abs(2 * l - 1)) * s
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch h {
        case ..<1: (c, x, 0)
        case ..<2: (x, c, 0)
        case ..<3: (0, c, x)
        case ..<4: (0, x, c)
        case ..<5: (x, 0, c)
        default: (c, 0, x)
        }
        let m = l - c / 2
        return Color(.sRGB, red: r + m, green: g + m, blue: b + m)
    }

    static func hue(of color: Color) -> Double {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .systemBlue
        return Double(ns.hueComponent) * 360
    }

    init(seed: Color, dark: Bool) {
        let h = Self.hue(of: seed)
        let t = { (hue: Double, chroma: Double, light: Double, darkTone: Double) in
            Self.tone(hue, chroma, dark ? darkTone : light)
        }
        isDark = dark
        primary = t(h, 0.62, 42, 80)
        onPrimary = t(h, 0.6, 100, 18)
        primaryContainer = t(h, 0.75, 88, 30)
        onPrimaryContainer = t(h, 0.7, 12, 90)
        secondary = t(h - 40, 0.4, 50, 74)
        secondaryContainer = t(h, 0.28, 89, 28)
        onSecondaryContainer = t(h, 0.3, 14, 88)
        tertiary = t(h + 60, 0.5, 42, 80)
        tertiaryContainer = t(h + 60, 0.6, 88, 30)
        onTertiaryContainer = t(h + 60, 0.6, 12, 90)
        surface = t(h, 0.45, 97, 7)
        surfaceContainer = t(h, 0.5, 93, 12)
        surfaceContainerHigh = t(h, 0.5, 90, 17)
        surfaceContainerHighest = t(h, 0.5, 87, 22)
        onSurface = t(h, 0.1, 11, 91)
        onSurfaceVariant = t(h, 0.1, 32, 78)
        outlineVariant = t(h, 0.12, 80, 30)
    }

    /// The three accent families, for things that need their own color (senders, categories).
    func family(_ i: Int) -> (container: Color, on: Color, accent: Color) {
        switch abs(i) % 3 {
        case 0: (primaryContainer, onPrimaryContainer, primary)
        case 1: (tertiaryContainer, onTertiaryContainer, tertiary)
        default: (secondaryContainer, onSecondaryContainer, onSecondaryContainer)
        }
    }
}

/// Material 3 Expressive shapes: scalloped "cookies", clovers and soft polygons,
/// used for avatars, badges and big numbers.
struct ExpressiveShape: Shape {
    enum Kind: CaseIterable { case circle, cookie4, cookie6, cookie9, clover, squircle, sunny }
    var kind: Kind

    func path(in rect: CGRect) -> Path {
        switch kind {
        case .circle: return Path(ellipseIn: rect)
        case .squircle: return Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.32, style: .continuous)
        case .cookie4: return wave(rect, lobes: 4, depth: 0.12)
        case .cookie6: return wave(rect, lobes: 6, depth: 0.08)
        case .cookie9: return wave(rect, lobes: 9, depth: 0.055)
        case .clover: return wave(rect, lobes: 4, depth: 0.22)
        case .sunny: return wave(rect, lobes: 12, depth: 0.04)
        }
    }

    /// A circle whose radius rises and falls `lobes` times around: r = R (1 − d + d cos nθ).
    private func wave(_ rect: CGRect, lobes: Int, depth: Double) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let steps = 240
        for i in 0...steps {
            let a = Double(i) / Double(steps) * 2 * .pi
            let r = radius * (1 - depth + depth * cos(Double(lobes) * a))
            let pt = CGPoint(x: c.x + r * cos(a - .pi / 2), y: c.y + r * sin(a - .pi / 2))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}
