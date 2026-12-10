import SwiftUI

/// A soft gradient wallpaper made from a few colors (usually a photo's palette).
/// `seed` picks the arrangement, so the same colors can give different looks.
struct GradientWallpaper: Codable, Hashable {
    /// 3–5 colors as "#RRGGBB", most important first.
    var colors: [String]
    var seed: Int = 0
    /// Drifts very slowly. Off by default: a still wallpaper costs nothing.
    var animated = false

    /// The colors at the 3×3 mesh points, row by row from the top-left.
    /// The lightest colors go up top, the darkest down low, so widgets at the
    /// bottom of the screen sit on calm, even color and the sky feels natural.
    var meshColors: [SIMD3<Double>] {
        let parsed = colors.compactMap(Self.rgb)
        guard !parsed.isEmpty else { return Array(repeating: SIMD3(0.1, 0.1, 0.15), count: 9) }
        let byLight = parsed.sorted { Self.luminance($0) > Self.luminance($1) }
        var rng = SplitMix(seed: UInt64(bitPattern: Int64(seed)))
        // Three rows: light, middle, dark. Each row mixes neighbours a little.
        func pick(_ band: ClosedRange<Double>) -> SIMD3<Double> {
            let t = Double.random(in: band, using: &rng)
            let x = t * Double(byLight.count - 1)
            let i = Int(x), f = x - Double(i)
            let a = byLight[i], b = byLight[min(byLight.count - 1, i + 1)]
            return a + (b - a) * f
        }
        var result: [SIMD3<Double>] = []
        for band in [0.0...0.4, 0.25...0.75, 0.6...1.0] {
            for _ in 0..<3 { result.append(Self.livelier(pick(band))) }
        }
        return result
    }

    /// Inner mesh points, nudged by the seed so each arrangement differs.
    func meshPoints(phase: Double = 0) -> [SIMD2<Float>] {
        var rng = SplitMix(seed: UInt64(bitPattern: Int64(seed &* 7919 &+ 17)))
        var points: [SIMD2<Float>] = []
        for row in 0..<3 {
            for col in 0..<3 {
                var x = Double(col) / 2, y = Double(row) / 2
                let jx = Double.random(in: -0.25...0.25, using: &rng)
                let jy = Double.random(in: -0.16...0.16, using: &rng)
                let speed = Double.random(in: 0.6...1.4, using: &rng)
                // Edge points slide along their edge only, so the mesh always fills the screen.
                if col == 1 { x += jx + sin(phase * speed) * 0.08 }
                if row == 1 { y += jy + cos(phase * speed * 0.8) * 0.06 }
                points.append(SIMD2(Float(x), Float(y)))
            }
        }
        return points
    }

    var averageLuminance: Double {
        let c = meshColors
        return c.map(Self.luminance).reduce(0, +) / Double(c.count)
    }

    /// The most colorful of the colors, for widget tinting.
    var seedColor: Color {
        let parsed = colors.compactMap(Self.rgb)
        let best = parsed.max { ($0.max() - $0.min()) < ($1.max() - $1.min()) } ?? SIMD3(0.3, 0.4, 0.6)
        return Color(.sRGB, red: best.x, green: best.y, blue: best.z)
    }

    static func rgb(_ hex: String) -> SIMD3<Double>? {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return SIMD3(Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF)) / 255
    }

    /// A little more color than the photo's average, which tends to look grey once blurred.
    static func livelier(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let grey = SIMD3(repeating: luminance(c))
        let v = grey + (c - grey) * 1.25
        return v.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
    }

    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// A gradient from a photo's analysis.
    static func from(_ analysis: PhotoAnalysis, seed: Int = 0) -> GradientWallpaper {
        GradientWallpaper(colors: analysis.palette, seed: seed)
    }

    /// Hand-picked starting points for styles without a photo.
    static let presets: [(name: String, gradient: GradientWallpaper)] = [
        ("Dawn", .init(colors: ["#FBD3B0", "#F49A8E", "#8E6FB5", "#3A3F7A"], seed: 1)),
        ("Lagoon", .init(colors: ["#CFF4EE", "#6FD0C5", "#2C8FA8", "#183A5A"], seed: 2)),
        ("Moss", .init(colors: ["#E4E8C8", "#9DB884", "#4F7A5A", "#1F3A2E"], seed: 3)),
        ("Night", .init(colors: ["#5B6EA8", "#2E3A6E", "#171C3D", "#0A0C1C"], seed: 4)),
        ("Ember", .init(colors: ["#FFD39A", "#F08A4B", "#B23A48", "#3D1A2F"], seed: 5)),
    ]
}

/// Small, repeatable random numbers (the same seed always gives the same look).
struct SplitMix: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - Drawing

struct GradientWallpaperView: View {
    let gradient: GradientWallpaper
    /// Off in offscreen renders, which need one still frame.
    var allowMotion = true
    /// Draws the macOS 14 version even on newer systems (for comparing in snapshots).
    var forceFallback = false

    var body: some View {
        if gradient.animated && allowMotion {
            // A slow drift: 15 frames a second is plenty for motion this gentle.
            TimelineView(.animation(minimumInterval: 1.0 / 15)) { context in
                frame(phase: context.date.timeIntervalSinceReferenceDate / 9)
            }
        } else {
            frame(phase: 0)
        }
    }

    @ViewBuilder private func frame(phase: Double) -> some View {
        let colors = gradient.meshColors.map { Color(.sRGB, red: $0.x, green: $0.y, blue: $0.z) }
        if #available(macOS 15.0, *), !forceFallback {
            MeshGradient(width: 3, height: 3, points: gradient.meshPoints(phase: phase), colors: colors,
                         background: colors[4], smoothsColors: true)
                .overlay(Grain())
        } else {
            LayeredGradient(colors: colors, points: gradient.meshPoints(phase: phase))
                .overlay(Grain())
        }
    }
}

/// macOS 14: the same nine colors as soft radial glows over a top-to-bottom blend.
private struct LayeredGradient: View {
    let colors: [Color]
    let points: [SIMD2<Float>]

    var body: some View {
        GeometryReader { geo in
            let r = max(geo.size.width, geo.size.height) * 0.6
            ZStack {
                LinearGradient(colors: [colors[1], colors[4], colors[7]], startPoint: .top, endPoint: .bottom)
                // Each glow fills the whole screen, centred on its mesh point, and fades out softly.
                ForEach([0, 2, 4, 6, 8], id: \.self) { i in
                    RadialGradient(stops: [.init(color: colors[i].opacity(0.85), location: 0),
                                           .init(color: colors[i].opacity(0.4), location: 0.45),
                                           .init(color: colors[i].opacity(0), location: 1)],
                                   center: UnitPoint(x: CGFloat(points[i].x), y: CGFloat(points[i].y)),
                                   startRadius: 0, endRadius: r)
                }
            }
        }
    }
}

/// A faint, fixed film grain so smooth gradients don't band on big screens:
/// one small noise tile, made once and repeated.
private struct Grain: View {
    var body: some View {
        Image(decorative: Self.tile, scale: 2)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
    }

    static let tile: CGImage = {
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var rng = SplitMix(seed: 42)
        for i in 0..<(side * side) {
            let v = Double(rng.next() % 1000) / 1000
            // Premultiplied: light specks and dark specks, the rest clear.
            if v > 0.85 { let a: UInt8 = 9; pixels[i * 4] = a; pixels[i * 4 + 1] = a; pixels[i * 4 + 2] = a; pixels[i * 4 + 3] = a }
            else if v < 0.15 { pixels[i * 4 + 3] = 11 }
        }
        let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }()
}
