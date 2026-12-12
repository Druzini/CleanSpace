import SwiftUI

/// A style's wallpaper: a photo, usually from the library. The built-in scenes
/// drawn in code only stand in while the library has no photos.
struct WallpaperView: View {
    let style: Style
    /// Off for tools that render offscreen once and don't need the cache.
    var cached = true

    var body: some View {
        ZStack {
            if let path = style.customWallpaperPath {
                GeometryReader { geo in
                    PhotoWallpaper(path: path, size: geo.size, waitForDecode: !cached)
                }
            } else if cached {
                GeometryReader { geo in
                    BakedWallpaper(kind: style.wallpaper, size: geo.size)
                }
            } else {
                BuiltInWallpaperView(kind: style.wallpaper)
            }
            if style.dim > 0 { Color.black.opacity(style.dim) }
        }
        .clipped()
    }
}

/// A built-in scene drawn once into a bitmap the size of the screen, then shown
/// as a plain image. The scenes use big blurs and Canvas drawing that cost a few
/// hundred milliseconds to draw; a style switch should only swap a picture.
private struct BakedWallpaper: View {
    let kind: BuiltInWallpaper
    let size: CGSize
    @ObservedObject private var store = BakedWallpapers.shared

    var body: some View {
        if let image = store.image(kind, size) {
            Image(decorative: image, scale: store.scale).resizable()
        } else {
            BuiltInWallpaperView(kind: kind)
                .onChange(of: size, initial: true) { store.bake(kind, size) }
        }
    }
}

@MainActor
final class BakedWallpapers: ObservableObject {
    static let shared = BakedWallpapers()
    @Published private var images: [String: CGImage] = [:]
    private var pending: Set<String> = []
    var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    private func key(_ kind: BuiltInWallpaper, _ size: CGSize) -> String {
        "\(kind.rawValue)-\(Int(size.width))x\(Int(size.height))@\(Int(scale))"
    }

    func image(_ kind: BuiltInWallpaper, _ size: CGSize) -> CGImage? { images[key(kind, size)] }

    /// Draws the scene on a later turn of the run loop, so the caller's frame isn't held up.
    func bake(_ kind: BuiltInWallpaper, _ size: CGSize) {
        guard size.width > 100, size.height > 100 else { return }
        let k = key(kind, size)
        guard images[k] == nil, !pending.contains(k) else { return }
        pending.insert(k)
        DispatchQueue.main.async { [self] in
            let renderer = ImageRenderer(content: BuiltInWallpaperView(kind: kind).frame(width: size.width, height: size.height))
            renderer.scale = scale
            renderer.isOpaque = true
            if let cg = renderer.cgImage { images[k] = cg }
            pending.remove(k)
        }
    }

    /// Bakes every built-in scene for this screen size ahead of time, one per run loop turn.
    func prepareAll(for size: CGSize) {
        for kind in BuiltInWallpaper.allCases { bake(kind, size) }
    }
}

/// A photo wallpaper decoded at screen size on a background thread. Until it's
/// ready the photo's average color fills the screen, so nothing blocks a switch.
struct PhotoWallpaper: View {
    let path: String
    let size: CGSize
    /// Offscreen renders (snapshots) need the picture right away.
    var waitForDecode = false
    @ObservedObject private var store = DecodedPhotos.shared

    var body: some View {
        let maxPixel = Int(max(size.width, size.height) * store.scale)
        if let image = waitForDecode ? store.decodeNow(path, maxPixel: maxPixel) : store.image(path, maxPixel: maxPixel) {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
                .frame(width: size.width, height: size.height).clipped()
        } else {
            (WallpaperCache.averageColor(path) ?? .black)
                // For every size, not only the first: the desktop window starts at zero and is
                // then stretched to the screen, and displays change.
                .onChange(of: maxPixel, initial: true) { store.decode(path, maxPixel: maxPixel) }
        }
    }
}

@MainActor
final class DecodedPhotos: ObservableObject {
    static let shared = DecodedPhotos()
    @Published private var images: [String: CGImage] = [:]
    private var pending: Set<String> = []
    var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    /// Rounded up so small size changes reuse the same decode.
    private func key(_ path: String, _ maxPixel: Int) -> String { "\(path)@\((maxPixel + 255) / 256 * 256)" }

    func image(_ path: String, maxPixel: Int) -> CGImage? { images[key(path, maxPixel)] }
    func isDecoded(_ path: String, maxPixel: Int) -> Bool { images[key(path, maxPixel)] != nil }

    func decode(_ path: String, maxPixel: Int) {
        guard maxPixel > 0 else { return }
        let k = key(path, maxPixel)
        guard images[k] == nil, !pending.contains(k) else { return }
        pending.insert(k)
        let target = (maxPixel + 255) / 256 * 256
        Task.detached(priority: .userInitiated) {
            let image = WallpaperCache.thumbnail(path, maxPixel: target)
            await MainActor.run {
                if let image { self.images[k] = image }
                self.pending.remove(k)
            }
        }
    }

    func decodeNow(_ path: String, maxPixel: Int) -> CGImage? {
        let k = key(path, maxPixel)
        if let image = images[k] { return image }
        let image = WallpaperCache.thumbnail(path, maxPixel: (maxPixel + 255) / 256 * 256)
        images[k] = image
        return image
    }
}

/// Small facts about user wallpapers, read from tiny decodes (never the full image).
@MainActor
enum WallpaperCache {
    /// Decodes the picture no larger than `maxPixel` on its long side, upright.
    nonisolated static func thumbnail(_ path: String, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static var smalls: [String: CGImage] = [:]

    /// A 64-pixel version used for colors and brightness.
    static func small(_ path: String) -> CGImage? {
        if let cached = smalls[path] { return cached }
        let image = thumbnail(path, maxPixel: 64)
        smalls[path] = image
        return image
    }

    private static var averages: [String: Color] = [:]

    static func averageColor(_ path: String) -> Color? {
        if let cached = averages[path] { return cached }
        guard let cg = small(path) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = Color(.sRGB, red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
        averages[path] = color
        return color
    }

    private static var luminances: [String: Double] = [:]

    /// Average brightness of the image, 0…1 (sampled at 16×16, cached).
    static func luminance(_ path: String) -> Double? {
        if let cached = luminances[path] { return cached }
        guard let cg = small(path) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        guard let ctx = CGContext(data: &pixels, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
        }
        let value = total / (256 * 255)
        luminances[path] = value
        return value
    }
}

struct BuiltInWallpaperView: View {
    let kind: BuiltInWallpaper

    var body: some View {
        Group {
            switch kind {
            case .duskLake: DuskLake()
            case .sage: Sage()
            case .cinema: Cinema()
            case .neonGrid: NeonGrid()
            case .skyPaper: SkyPaper()
            }
        }
        .drawingGroup()
    }
}

// MARK: - Dusk Lake (sunset over still water, framed by hills)

private struct DuskLake: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let horizon = h * 0.56

            // Sky
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: horizon + 1)), with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(hex: "#2C3E5C")!, location: 0),
                    .init(color: Color(hex: "#6F86A6")!, location: 0.45),
                    .init(color: Color(hex: "#D9A77E")!, location: 0.82),
                    .init(color: Color(hex: "#F2B27A")!, location: 1),
                ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon)))

            // Sun glow on the horizon
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.25, y: horizon - h * 0.12, width: w * 0.5, height: h * 0.24)),
                     with: .radialGradient(Gradient(colors: [Color(hex: "#FFD6A0")!.opacity(0.75), .clear]),
                                           center: CGPoint(x: w * 0.5, y: horizon), startRadius: 0, endRadius: w * 0.25))

            // Distant blue range
            var far = Path()
            far.move(to: CGPoint(x: w * 0.28, y: horizon))
            far.addCurve(to: CGPoint(x: w * 0.5, y: horizon - h * 0.018),
                         control1: CGPoint(x: w * 0.35, y: horizon - h * 0.025), control2: CGPoint(x: w * 0.42, y: horizon - h * 0.01))
            far.addCurve(to: CGPoint(x: w * 0.72, y: horizon),
                         control1: CGPoint(x: w * 0.58, y: horizon - h * 0.028), control2: CGPoint(x: w * 0.66, y: horizon - h * 0.006))
            far.closeSubpath()
            ctx.fill(far, with: .color(Color(hex: "#5A6C8A")!.opacity(0.8)))

            // Dark hills, left and right
            let hill = Color(hex: "#1A1F28")!
            var left = Path()
            left.move(to: CGPoint(x: 0, y: horizon - h * 0.11))
            left.addCurve(to: CGPoint(x: w * 0.42, y: horizon),
                          control1: CGPoint(x: w * 0.12, y: horizon - h * 0.10), control2: CGPoint(x: w * 0.26, y: horizon - h * 0.03))
            left.addLine(to: CGPoint(x: 0, y: horizon))
            left.closeSubpath()
            ctx.fill(left, with: .color(hill))

            var right = Path()
            right.move(to: CGPoint(x: w, y: horizon - h * 0.1))
            right.addCurve(to: CGPoint(x: w * 0.6, y: horizon),
                           control1: CGPoint(x: w * 0.88, y: horizon - h * 0.085), control2: CGPoint(x: w * 0.72, y: horizon - h * 0.02))
            right.addLine(to: CGPoint(x: w, y: horizon))
            right.closeSubpath()
            ctx.fill(right, with: .color(hill))

            // Water: the sky mirrored and darkened toward the viewer
            ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)), with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(hex: "#C79C78")!, location: 0),
                    .init(color: Color(hex: "#7E8799")!, location: 0.25),
                    .init(color: Color(hex: "#3A4250")!, location: 0.6),
                    .init(color: Color(hex: "#1E232C")!, location: 1),
                ]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))

            // Hill reflections
            var leftReflection = left
            leftReflection = leftReflection.applying(CGAffineTransform(translationX: 0, y: 2 * horizon).scaledBy(x: 1, y: -1))
            ctx.fill(leftReflection, with: .color(hill.opacity(0.55)))
            var rightReflection = right
            rightReflection = rightReflection.applying(CGAffineTransform(translationX: 0, y: 2 * horizon).scaledBy(x: 1, y: -1))
            ctx.fill(rightReflection, with: .color(hill.opacity(0.55)))

            // Soft light streak on the water
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.42, y: horizon, width: w * 0.16, height: h * 0.3)),
                     with: .radialGradient(Gradient(colors: [Color(hex: "#F6C99A")!.opacity(0.35), .clear]),
                                           center: CGPoint(x: w * 0.5, y: horizon + h * 0.02), startRadius: 0, endRadius: h * 0.2))

            // Faint ripples
            for i in 0..<28 {
                let y = horizon + (h - horizon) * pow(Double(i) / 28, 1.6) + 4
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: w, y: y))
                ctx.stroke(line, with: .color(.white.opacity(0.025)), lineWidth: 1)
            }
        }
    }
}

// MARK: - Sage (calm study greens)

private struct Sage: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#E4EBDD")!, Color(hex: "#A9BFA6")!, Color(hex: "#7E9C83")!],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                let s = geo.size
                Circle().fill(Color.white.opacity(0.35)).frame(width: s.width * 0.6)
                    .blur(radius: 120).position(x: s.width * 0.2, y: s.height * 0.15)
                Circle().fill(Color(hex: "#5E8466")!.opacity(0.35)).frame(width: s.width * 0.5)
                    .blur(radius: 140).position(x: s.width * 0.85, y: s.height * 0.85)
            }
        }
    }
}

// MARK: - Cinema (dark, deep color for watching)

private struct Cinema: View {
    var body: some View {
        ZStack {
            Color(hex: "#07070D")!
            GeometryReader { geo in
                let s = geo.size
                Circle().fill(Color(hex: "#6B2A8C")!.opacity(0.55)).frame(width: s.width * 0.55)
                    .blur(radius: 160).position(x: s.width * 0.25, y: s.height * 0.3)
                Circle().fill(Color(hex: "#1D3A8A")!.opacity(0.55)).frame(width: s.width * 0.5)
                    .blur(radius: 170).position(x: s.width * 0.8, y: s.height * 0.65)
                Circle().fill(Color(hex: "#B3264A")!.opacity(0.3)).frame(width: s.width * 0.3)
                    .blur(radius: 140).position(x: s.width * 0.55, y: s.height * 0.95)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// MARK: - Neon Grid (retro synth horizon)

private struct NeonGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let horizon = h * 0.55
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(hex: "#05010F")!, Color(hex: "#1B0436")!, Color(hex: "#3A0A52")!]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon)))

            // Striped sun
            let r = h * 0.2
            let sunRect = CGRect(x: w / 2 - r, y: horizon - r * 1.4, width: r * 2, height: r * 2)
            var sunCtx = ctx
            sunCtx.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: horizon)))
            sunCtx.fill(Path(ellipseIn: sunRect), with: .linearGradient(
                Gradient(colors: [Color(hex: "#FFD166")!, Color(hex: "#FF4FA3")!, Color(hex: "#9B2CFF")!]),
                startPoint: CGPoint(x: 0, y: sunRect.minY), endPoint: CGPoint(x: 0, y: sunRect.maxY)))
            for i in 0..<7 {
                let y = sunRect.midY + CGFloat(i) * r * 0.13
                sunCtx.fill(Path(CGRect(x: sunRect.minX, y: y, width: sunRect.width, height: CGFloat(i + 1) * 1.6)),
                            with: .color(Color(hex: "#1B0436")!))
            }
            ctx.fill(Path(ellipseIn: sunRect.insetBy(dx: -r * 0.6, dy: -r * 0.6)), with: .radialGradient(
                Gradient(colors: [Color(hex: "#FF4FA3")!.opacity(0.25), .clear]),
                center: CGPoint(x: sunRect.midX, y: sunRect.midY), startRadius: r * 0.8, endRadius: r * 1.6))

            // Ground
            ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)),
                     with: .linearGradient(Gradient(colors: [Color(hex: "#12002A")!, .black]),
                                           startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
            let grid = Color(hex: "#00E5FF")!
            for i in 0..<18 {
                let t = pow(Double(i) / 18, 2.2)
                let y = horizon + (h - horizon) * t
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: w, y: y))
                ctx.stroke(line, with: .color(grid.opacity(0.15 + 0.5 * t)), lineWidth: 1 + t)
            }
            for i in -16...16 {
                var line = Path()
                line.move(to: CGPoint(x: w / 2 + CGFloat(i) * w * 0.012, y: horizon))
                line.addLine(to: CGPoint(x: w / 2 + CGFloat(i) * w * 0.12, y: h))
                ctx.stroke(line, with: .color(Color(hex: "#FF4FA3")!.opacity(0.45)), lineWidth: 1)
            }
            var glow = Path()
            glow.move(to: CGPoint(x: 0, y: horizon))
            glow.addLine(to: CGPoint(x: w, y: horizon))
            ctx.stroke(glow, with: .color(Color(hex: "#FF4FA3")!), lineWidth: 2)
        }
    }
}

// MARK: - Sky Paper (bright and clean for work)

private struct SkyPaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#EEF4FB")!, Color(hex: "#C9DAEE")!, Color(hex: "#9FB8D8")!],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { geo in
                let s = geo.size
                Ellipse().fill(Color.white.opacity(0.7)).frame(width: s.width * 0.7, height: s.height * 0.35)
                    .blur(radius: 90).position(x: s.width * 0.35, y: s.height * 0.25)
                Ellipse().fill(Color(hex: "#7FA3D1")!.opacity(0.35)).frame(width: s.width * 0.6, height: s.height * 0.3)
                    .blur(radius: 110).position(x: s.width * 0.75, y: s.height * 0.8)
            }
        }
    }
}
