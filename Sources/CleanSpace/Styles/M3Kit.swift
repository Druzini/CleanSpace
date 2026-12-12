import AppKit
import SwiftUI

// The shared kit for widgets in Google's Material 3 Expressive look
// (docs/design/WIDGET-DESIGN.md). Every widget builds from these parts, so a
// style only has to change the scheme and the card to restyle them all.

// MARK: - Seed color

extension BuiltInWallpaper {
    /// The color dynamic theming starts from, picked from each scene.
    var seed: Color {
        switch self {
        case .duskLake: Color(hex: "#E07A5F")!
        case .sage: Color(hex: "#5E8C61")!
        case .cinema: Color(hex: "#C2334D")!
        case .neonGrid: Color(hex: "#E040FB")!
        case .skyPaper: Color(hex: "#4A8FE0")!
        }
    }
}

extension WallpaperCache {
    private static var seeds: [String: Color] = [:]

    /// The wallpaper's most telling color: pixels averaged with the colorful ones
    /// counting most, so a grey sky with an orange sunset seeds orange.
    static func seed(_ path: String) -> Color? {
        if let cached = seeds[path] { return cached }
        guard let cg = small(path) else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        var r = 0.0, g = 0.0, b = 0.0, weight = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255, pg = Double(pixels[i + 1]) / 255, pb = Double(pixels[i + 2]) / 255
            let chroma = max(pr, pg, pb) - min(pr, pg, pb)
            let w = 0.05 + chroma * chroma * 4
            r += pr * w; g += pg * w; b += pb * w; weight += w
        }
        let color = Color(.sRGB, red: r / weight, green: g / weight, blue: b / weight)
        seeds[path] = color
        return color
    }
}

extension Style {
    /// Where this style's widget colors come from: its wallpaper.
    @MainActor var seed: Color {
        if let derived = derivedColors { return derived.seed.color }
        if let path = customWallpaperPath, let seed = WallpaperCache.seed(path) { return seed }
        return wallpaper.seed
    }
}

// MARK: - Type

/// Material's type roles in the style's font (rounded when the style has no preference).
struct M3Font {
    var design: Font.Design = .rounded

    func display(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: design).monospacedDigit()
    }
    func title(_ size: CGFloat = 15) -> Font { .system(size: size, weight: .semibold, design: design) }
    func label(_ size: CGFloat = 13, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: design) }
    func body(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: design) }
}

extension WidgetTheme {
    var type: M3Font { M3Font(design: font == .default ? .rounded : font) }
}

// MARK: - Card surface

/// The card behind every widget, per look. Material's tonal container on solid
/// looks; frosted glass tinted with the same container on see-through ones.
struct M3Surface<S: InsettableShape>: View {
    let look: WidgetLook
    let scheme: MaterialScheme
    let shape: S

    var body: some View {
        switch look {
        case .glass:
            ZStack { shape.fill(.ultraThinMaterial); shape.fill(scheme.surfaceContainer.opacity(0.5)) }
        case .frost:
            ZStack { shape.fill(.regularMaterial); shape.fill(scheme.surfaceContainer.opacity(0.7)) }
        case .light, .dark:
            shape.fill(scheme.surfaceContainer)
        case .neon:
            ZStack { shape.fill(Color.black.opacity(0.86)); shape.fill(scheme.primary.opacity(0.07)) }
        }
    }
}

// MARK: - Shapes and corners

extension RectangleCornerRadii {
    /// Material's connected groups: big corners on the outside, small ones inside.
    static func connected(first: Bool, last: Bool, big: CGFloat = 18, small: CGFloat = 4) -> RectangleCornerRadii {
        RectangleCornerRadii(topLeading: first ? big : small, bottomLeading: last ? big : small,
                             bottomTrailing: last ? big : small, topTrailing: first ? big : small)
    }

    /// The same corners turned for a row of tiles: big on the strip's left and right ends.
    var sideways: RectangleCornerRadii {
        RectangleCornerRadii(topLeading: topLeading, bottomLeading: topTrailing, bottomTrailing: bottomTrailing, topTrailing: bottomLeading)
    }

    /// The same for a two-column grid of `count` tiles.
    static func grid(_ i: Int, count: Int, big: CGFloat = 20, small: CGFloat = 6) -> RectangleCornerRadii {
        let left = i % 2 == 0, top = i < 2
        let lastRowStart = count - (count % 2 == 0 ? 2 : 1)
        let bottom = i >= lastRowStart
        let alone = left && i == count - 1  // an odd last tile spans its row's corners
        return RectangleCornerRadii(topLeading: left && top ? big : small,
                                    bottomLeading: left && bottom ? big : small,
                                    bottomTrailing: (!left || alone) && bottom ? big : small,
                                    topTrailing: (!left && top) || (alone && top) || (top && count == 1) ? big : small)
    }
}

extension ExpressiveShape.Kind {
    /// A steady shape per index, for avatars and tags.
    static func pick(_ i: Int) -> ExpressiveShape.Kind {
        let kinds: [ExpressiveShape.Kind] = [.cookie9, .circle, .cookie6, .squircle, .cookie4]
        return kinds[abs(i) % kinds.count]
    }
}

/// A stable number from a string (FNV-1a), for steady colors and shapes per name.
func stableIndex(_ s: String) -> Int {
    var h: UInt32 = 2_166_136_261
    for u in s.unicodeScalars { h = (h ^ u.value) &* 16_777_619 }
    return Int(h % 9973)
}

// MARK: - Parts

/// The widget's title row: its symbol in a cookie, the title, and an optional trailing view.
struct M3Header<Trailing: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.widgetTheme) private var theme
    @Environment(\.cardHasBand) private var hasBand

    var body: some View {
        if hasBand {
            // The card's band shows the title and this header's trailing content.
            Color.clear.frame(height: 0)
                .preference(key: BandInfoKey.self, value: BandInfo(title: title, trailing: AnyView(trailing)))
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.m3.onPrimaryContainer)
                .frame(width: 28, height: 28)
                .background(ExpressiveShape(kind: .cookie9).fill(theme.m3.primaryContainer))
                .neonGlow(theme.m3.primary, radius: 5)
            Text(title).font(theme.type.title()).foregroundStyle(theme.m3.onSurface).lineLimit(1)
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension M3Header where Trailing == EmptyView {
    init(title: String, symbol: String) { self.init(title: title, symbol: symbol) { EmptyView() } }
}

/// A filled pill: counts, status, "12 new".
struct M3Chip: View {
    let text: String
    var symbol: String?
    var tonal = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
            Text(text).font(theme.type.label(12, .bold)).lineLimit(1)
        }
        .foregroundStyle(tonal ? theme.m3.onSecondaryContainer : theme.m3.onPrimary)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(tonal ? theme.m3.secondaryContainer : theme.m3.primary))
        .fixedSize()
        .layoutPriority(1)
    }
}

/// A tonal pill button with an optional symbol.
struct M3Button: View {
    let title: String
    var symbol: String?
    var filled = false
    let action: () -> Void
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                Text(title).font(theme.type.label(13)).lineLimit(1)
            }
            .foregroundStyle(filled ? theme.m3.onPrimary : theme.m3.onPrimaryContainer)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(filled ? theme.m3.primary : theme.m3.primaryContainer))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A round icon button; `prominent` is the big filled one (play, start).
struct M3IconButton: View {
    let symbol: String
    var size: CGFloat = 36
    var prominent = false
    var shape: ExpressiveShape.Kind = .circle
    let action: () -> Void
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(prominent ? theme.m3.onPrimary : theme.m3.onSecondaryContainer)
                .frame(width: size, height: size)
                .background(ExpressiveShape(kind: shape).fill(prominent ? theme.m3.primary : theme.m3.secondaryContainer))
                .contentShape(Circle())
                .neonGlow(prominent ? theme.m3.primary : .clear, radius: 6)
        }
        .buttonStyle(.plain)
    }
}

/// A letter or symbol in its own color family and shape: senders, apps, cities.
struct M3Token: View {
    let text: String
    var symbol: String?
    let index: Int
    var size: CGFloat = 28
    var inverted = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        let family = theme.m3.family(index)
        Group {
            if let symbol {
                Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold))
            } else {
                Text(text).font(.system(size: size * 0.42, weight: .bold, design: theme.type.design))
            }
        }
        .foregroundStyle(inverted ? family.container : family.on)
        .frame(width: size, height: size)
        .background(ExpressiveShape(kind: .pick(index)).fill(inverted ? family.on : family.container))
    }
}

/// A big number inside a scalloped cookie: the widget's one headline figure.
struct M3CookieNumber: View {
    let text: String
    var size: CGFloat = 96
    var kind: ExpressiveShape.Kind = .cookie9
    var onHero = false
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.type.display(size * (text.count > 2 ? 0.3 : 0.4)))
            .minimumScaleFactor(0.5).lineLimit(1)
            .foregroundStyle(theme.m3.onPrimaryContainer)
            .padding(size * 0.12)
            .frame(width: size, height: size)
            .background(ExpressiveShape(kind: kind).fill(theme.m3.primaryContainer))
            .neonGlow(theme.m3.primary, radius: 8)
    }
}

extension View {
    /// A row in a connected list: tonal fill, big corners only at the group's ends.
    func m3Row(first: Bool, last: Bool, fill: Color? = nil) -> some View {
        modifier(M3RowModifier(first: first, last: last, fill: fill))
    }
}

private struct M3RowModifier: ViewModifier {
    let first: Bool, last: Bool
    var fill: Color?
    @Environment(\.widgetTheme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(UnevenRoundedRectangle(cornerRadii: .connected(first: first, last: last), style: .continuous)
                .fill(fill ?? theme.m3.surfaceContainerHighest))
    }
}

// MARK: - Progress

/// Material 3 Expressive's wavy progress: a thick soft track and a wavy arc.
struct M3WavyRing: View {
    var progress: Double
    var lineWidth: CGFloat = 8
    var color: Color?
    var wavy = true
    var track: Color?
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2)
                .stroke(track ?? theme.m3.surfaceContainerHighest, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            WavyArc(progress: max(0.001, min(1, progress)), amplitude: wavy ? lineWidth * 0.22 : 0,
                    inset: lineWidth / 2 + (wavy ? lineWidth * 0.22 : 0), wavelength: max(10, lineWidth * 2.6))
                .stroke(color ?? theme.m3.primary, style: StrokeStyle(lineWidth: lineWidth * 0.75, lineCap: .round, lineJoin: .round))
                .neonGlow(color ?? theme.m3.primary, radius: 6)
        }
    }
}

/// An arc from 12 o'clock clockwise whose radius ripples.
struct WavyArc: Shape {
    var progress: Double
    var amplitude: CGFloat
    var inset: CGFloat
    var waves: Double = 14
    /// When set, the number of waves follows the size, so big rings ripple as finely as small ones.
    var wavelength: CGFloat?

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - inset
        let waves = wavelength.map { (2 * .pi * Double(radius) / Double($0)).rounded() } ?? self.waves
        let steps = max(2, Int(360 * progress))
        for i in 0...steps {
            let t = Double(i) / Double(steps) * progress
            let a = CGFloat(t * 2 * Double.pi - Double.pi / 2)
            let wave = CGFloat(t * waves * 2 * Double.pi)
            let r: CGFloat = radius + amplitude * sin(wave)
            let pt = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// The linear version: a wavy line for the played part, a flat track for the rest.
struct M3WavyBar: View {
    var progress: Double
    var height: CGFloat = 10
    var wavy = true
    var color: Color?
    var track: Color?
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, split = w * max(0, min(1, progress))
            ZStack(alignment: .leading) {
                Capsule().fill(track ?? theme.m3.surfaceContainerHighest)
                    .frame(width: max(0, w - split - 4), height: 4)
                    .offset(x: split + 4)
                WavyLine(amplitude: wavy ? height * 0.28 : 0)
                    .stroke(color ?? theme.m3.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: max(4, split), height: height)
                    .neonGlow(color ?? theme.m3.primary, radius: 4)
            }
            .frame(height: height)
        }
        .frame(height: height)
    }
}

struct WavyLine: Shape {
    var amplitude: CGFloat
    var wavelength: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = max(2, Int(rect.width / 2))
        for i in 0...steps {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(steps)
            let y = rect.midY + amplitude * sin((x - rect.minX) / wavelength * 2 * .pi)
            i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
        }
        return p
    }
}

/// A short empty or permission state in the kit's look.
struct M3EmptyState: View {
    let symbol: String
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?
    var compact = false
    @Environment(\.widgetTheme) private var theme
    @Environment(\.nativeLook) private var native

    /// Whichever fits the room: stacked and roomy, stacked and small, or side by side.
    var body: some View {
        if native {
            NativeMessage(symbol: symbol, title: title, actionTitle: actionTitle, action: action)
        } else {
            kit
        }
    }

    private var kit: some View {
        ViewThatFits(in: .vertical) {
            if !compact { stacked(big: true) }
            stacked(big: false)
            sideways
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func symbolCookie(_ side: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.37, weight: .bold))
            .foregroundStyle(theme.m3.onTertiaryContainer)
            .frame(width: side, height: side)
            .background(ExpressiveShape(kind: .cookie6).fill(theme.m3.tertiaryContainer))
    }

    private var text: some View {
        Text(title)
            .font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
    }

    private func stacked(big: Bool) -> some View {
        VStack(spacing: 8) {
            symbolCookie(big ? 60 : 44)
            text.multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action { M3Button(title: actionTitle, action: action) }
        }
        .frame(maxWidth: .infinity)
    }

    private var sideways: some View {
        HStack(spacing: 10) {
            symbolCookie(40)
            VStack(alignment: .leading, spacing: 6) {
                text.lineLimit(2).minimumScaleFactor(0.85)
                if let actionTitle, let action { M3Button(title: actionTitle, action: action) }
            }
            Spacer(minLength: 0)
        }
    }
}
