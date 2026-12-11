import Foundation
import SwiftUI

/// Colors a style takes from its background: the accent, the color widgets are
/// tinted with, and whether the wallpaper reads as light (under the widgets and
/// under the headline). Built-in scenes keep their hand-picked colors; photos and
/// gradients get theirs from their palette.
struct DerivedColors: Equatable {
    /// Buttons, selection, the Dock's highlight. Always readable on the widgets.
    var accent: SIMD3<Double>
    /// The color widget surfaces are tinted from (Material "seed").
    var seed: SIMD3<Double>
    /// Brightness of the whole background, after dimming.
    var luminance: Double
    /// Brightness of the top band, where the headline sits, after dimming.
    var topLuminance: Double

    var isLight: Bool { luminance > 0.6 }
    var topIsLight: Bool { topLuminance > 0.6 }
}

enum ColorEngine {
    /// Derived colors for the style's background, or nil for a built-in scene
    /// (or a photo not analysed yet), which keep the style's own colors.
    static func derive(_ style: Style) -> DerivedColors? {
        let keep = 1 - style.dim
        if let path = style.customWallpaperPath {
            guard let a = PhotoAnalysisIndex.shared.analysis(atPath: path) else { return nil }
            return derive(palette: a.palette, luminance: a.luminance * keep, topLuminance: a.topLuminance * keep,
                          widgetsDark: widgetsAreDark(style, light: a.luminance * keep > 0.6), warmth: a.warmth)
        }
        if let g = style.gradient {
            let mesh = g.meshColors
            let top = mesh[0..<3].map(GradientWallpaper.luminance).reduce(0, +) / 3
            let lum = g.averageLuminance
            return derive(palette: g.colors, luminance: lum * keep, topLuminance: top * keep,
                          widgetsDark: widgetsAreDark(style, light: lum * keep > 0.6), warmth: nil)
        }
        return nil
    }

    private static func widgetsAreDark(_ style: Style, light: Bool) -> Bool {
        if let fixed = CardPalette.surfaceIsDark(styleID: style.id) { return fixed }
        return switch style.look {
        case .light: false
        case .dark, .neon: true
        case .glass, .frost: !light
        }
    }

    static func derive(palette: [String], luminance: Double, topLuminance: Double,
                       widgetsDark: Bool, warmth: Double?) -> DerivedColors {
        let colors = palette.compactMap(GradientWallpaper.rgb)
        // The most colorful color that isn't nearly black or white carries the mood.
        let scored = colors.map { c -> (SIMD3<Double>, Double) in
            let hsl = HSL(c)
            let usable = hsl.l > 0.08 && hsl.l < 0.95
            return (c, usable ? hsl.chroma : -1)
        }
        let best = scored.max { $0.1 < $1.1 }
        var seed: SIMD3<Double>
        if let best, best.1 > 0.08 {
            seed = best.0
        } else {
            // A grey photo: lean on its warmth for a gentle, believable hue.
            let warm = (warmth ?? 0) > 0
            seed = warm ? SIMD3(0.86, 0.62, 0.38) : SIMD3(0.42, 0.6, 0.86)
        }
        // The accent: the seed with enough color to stand out, and enough contrast
        // against the widget surface (3:1, the WCAG level for controls).
        var hsl = HSL(seed)
        hsl.s = max(hsl.s, 0.55)
        let surface: SIMD3<Double> = widgetsDark ? SIMD3(repeating: 0.13) : SIMD3(repeating: 0.96)
        hsl.l = min(max(hsl.l, 0.3), 0.75)
        var accent = hsl.rgb
        var steps = 0
        while contrast(accent, surface) < 3, steps < 40 {
            hsl.l += widgetsDark ? 0.02 : -0.02
            hsl.l = min(max(hsl.l, 0), 1)
            accent = hsl.rgb
            steps += 1
        }
        seed = HSL(seed).rgb
        return DerivedColors(accent: accent, seed: seed, luminance: luminance, topLuminance: topLuminance)
    }

    // MARK: - WCAG

    static func relativeLuminance(_ c: SIMD3<Double>) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.x) + 0.7152 * lin(c.y) + 0.0722 * lin(c.z)
    }

    static func contrast(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let la = relativeLuminance(a), lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// Hue, saturation, lightness, for nudging colors without changing their hue.
struct HSL {
    var h: Double, s: Double, l: Double

    init(_ c: SIMD3<Double>) {
        let mx = c.max(), mn = c.min()
        l = (mx + mn) / 2
        let d = mx - mn
        if d < 1e-6 { h = 0; s = 0; return }
        s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        switch mx {
        case c.x: h = ((c.y - c.z) / d).truncatingRemainder(dividingBy: 6)
        case c.y: h = (c.z - c.x) / d + 2
        default: h = (c.x - c.y) / d + 4
        }
        h = (h * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    var chroma: Double { (1 - abs(2 * l - 1)) * s }

    var rgb: SIMD3<Double> {
        let c = chroma
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double)
        switch h {
        case ..<60: (r, g, b) = (c, x, 0)
        case ..<120: (r, g, b) = (x, c, 0)
        case ..<180: (r, g, b) = (0, c, x)
        case ..<240: (r, g, b) = (0, x, c)
        case ..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return SIMD3(r + m, g + m, b + m).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
    }
}

/// Photo analyses by file path, readable from any thread (styles resolve their
/// colors outside the main actor). PhotoLibrary keeps it current.
final class PhotoAnalysisIndex: @unchecked Sendable {
    static let shared = PhotoAnalysisIndex()
    private let lock = NSLock()
    private var byPath: [String: PhotoAnalysis] = [:]

    func analysis(atPath path: String) -> PhotoAnalysis? {
        lock.lock(); defer { lock.unlock() }
        return byPath[path]
    }

    /// Posted (on the main queue) after the analyses change.
    static let didChange = Notification.Name("PhotoAnalysisIndex.didChange")

    func replace(_ entries: [String: PhotoAnalysis]) {
        lock.lock(); byPath = entries; lock.unlock()
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }
}

extension SIMD3 where Scalar == Double {
    var color: Color { Color(.sRGB, red: x, green: y, blue: z) }
    var hex: String { PhotoAnalyzer.hex(self) }
}
