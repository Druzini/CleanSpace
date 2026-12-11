import AppKit
import SwiftUI

/// Design tokens for a style: one place that decides the widget surface,
/// border, shadow, corner radius, text scheme and headline color.
///
/// The text scheme follows what's *behind* the widgets: glass and frost are
/// see-through, so on a light wallpaper they turn light with dark text, and on
/// a dark one they stay dark with light text. That keeps text readable (WCAG
/// AA) on every wallpaper, including the user's own.
@MainActor
struct LookTokens {
    let look: WidgetLook
    let accent: Color
    let wallpaperIsLight: Bool
    /// The top of the wallpaper, behind the headline.
    let topIsLight: Bool

    init(style: Style) {
        look = style.look
        accent = style.accent
        if let derived = style.derivedColors {
            wallpaperIsLight = derived.isLight
            topIsLight = derived.topIsLight
            return
        }
        let light: Bool
        if let path = style.customWallpaperPath {
            light = (WallpaperCache.luminance(path) ?? 0) * (1 - style.dim) > 0.6
        } else {
            light = style.wallpaper.isLight && style.dim < 0.3
        }
        wallpaperIsLight = light
        topIsLight = light
    }

    /// Color scheme for content on widgets and the Dock.
    var scheme: ColorScheme {
        switch look {
        case .light: .light
        case .dark, .neon: .dark
        case .glass, .frost: wallpaperIsLight ? .light : .dark
        }
    }

    var isLightSurface: Bool { scheme == .light }

    /// Text drawn straight on the wallpaper (headline).
    var headline: Color { topIsLight ? Color.black.opacity(0.74) : .white }

    var cornerRadius: CGFloat { look == .frost ? 20 : 22 }
    static let padding: CGFloat = 14

    var shadowColor: Color {
        switch look {
        case .neon: accent.opacity(0.35)
        case .frost: .black.opacity(isLightSurface ? 0.08 : 0.14)
        case .glass: .black.opacity(0.08)
        default: .clear
        }
    }
    var shadowRadius: CGFloat { look == .neon ? 12 : 10 }
    var shadowY: CGFloat { look == .neon ? 0 : 4 }
}

/// Shared type scale. Numbers use tabular digits so clocks and stats don't jitter.
enum Typo {
    static let header = Font.subheadline.weight(.semibold)
    static let body = Font.callout
    static let caption = Font.caption
    static func display(_ size: CGFloat, weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

extension BuiltInWallpaper {
    /// Bright wallpapers need dark text on see-through widgets.
    var isLight: Bool {
        switch self {
        case .sage, .skyPaper: true
        case .duskLake, .cinema, .neonGrid: false
        }
    }
}
