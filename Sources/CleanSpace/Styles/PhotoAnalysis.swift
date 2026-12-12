import CoreGraphics
import Foundation
import ImageIO
import Vision

/// What CleanSpace knows about a wallpaper photo: how bright it is, its colors,
/// where the eye goes (the subject) and where it's quiet enough for widgets.
/// Computed once per photo and stored; every coordinate is relative to the
/// whole photo (0…1, origin top-left), so it holds for any screen.
struct PhotoAnalysis: Codable, Hashable {
    /// Bump when the analysis changes, so stored results are redone.
    static let currentVersion = 3
    static let columns = 16
    static let rows = 10

    var version = currentVersion
    /// Average brightness, 0 (black) … 1 (white).
    var luminance: Double
    /// Brightness of the top band, where a headline goes.
    var topLuminance: Double
    /// 3–5 colors, most common first, as "#RRGGBB".
    var palette: [String]
    /// How colorful the photo is, 0 (grey) … 1 (vivid).
    var colorfulness: Double
    /// Warm (+1, reds and oranges) … cool (−1, blues).
    var warmth: Double
    /// `columns × rows` cells, row by row from the top-left, 0 (quiet) … 1 (busy):
    /// how much each part draws the eye or is full of detail.
    var interest: [Double]
    /// The main subjects Vision found, as rects in photo coordinates (top-left origin).
    var subjects: [CGRect]
    var mood: [Mood]
    /// Width ÷ height of the upright photo (needed to know how it's cropped on a screen).
    var aspect: Double? = nil
    /// Mean brightness per cell, 0 … 1, laid out like `interest` (version 3 on).
    var brightness: [Double]? = nil
    /// Per cell, 0 … 1: dark, solid ground for widgets (trees, mountains, land).
    var mass: [Double]? = nil
    /// Per cell, 0 … 1: a light source or glow (sun, moon, lit path) to keep open.
    var light: [Double]? = nil
    /// Where the horizon runs, 0 (top) … 1 (bottom), when the photo has one.
    var horizon: Double? = nil

    enum Mood: String, Codable, CaseIterable {
        case bright, dark, warm, cool, vivid, muted, calm, busy
    }

    var isDark: Bool { luminance < 0.45 }

    func interest(column: Int, row: Int) -> Double { interest[row * Self.columns + column] }
    func mass(column: Int, row: Int) -> Double { mass?[row * Self.columns + column] ?? 0 }
    func light(column: Int, row: Int) -> Double { light?[row * Self.columns + column] ?? 0 }

    /// Cells quiet enough to place widgets over.
    func isQuiet(column: Int, row: Int, threshold: Double = 0.35) -> Bool {
        interest(column: column, row: row) < threshold
    }

    /// Share of the photo that's quiet.
    var quietShare: Double { Double(interest.filter { $0 < 0.35 }.count) / Double(interest.count) }
}

enum PhotoAnalyzer {
    /// Vision blocks its thread while it waits for others. On Swift's small shared pool, a few
    /// analyses at once can wait for each other forever, so they take turns on a queue of their own.
    private static let queue = DispatchQueue(label: "app.cleanspace.photo-analysis", qos: .utility)

    static func analysis(of url: URL) async -> PhotoAnalysis? {
        await inTurn { analyze(url) }
    }

    static func analysis(of image: CGImage) async -> PhotoAnalysis? {
        await inTurn { analyze(image) }
    }

    private static func inTurn(_ work: @escaping @Sendable () -> PhotoAnalysis?) async -> PhotoAnalysis? {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    /// Analyses the image file. Runs Vision; call off the main thread.
    static func analyze(_ url: URL) -> PhotoAnalysis? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 512]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return analyze(image)
    }

    static func analyze(_ image: CGImage) -> PhotoAnalysis? {
        // Work on a small copy: colors and detail don't need more.
        let w = 160, h = max(1, Int((160 * Double(image.height) / Double(image.width)).rounded()))
        guard let pixels = rgba(image, width: w, height: h) else { return nil }

        var lum = [Double](repeating: 0, count: w * h)
        var total = 0.0, top = 0.0, chroma = 0.0, warmth = 0.0
        let topRows = max(1, h / 4)
        for i in 0..<(w * h) {
            let r = Double(pixels[i * 4]) / 255, g = Double(pixels[i * 4 + 1]) / 255, b = Double(pixels[i * 4 + 2]) / 255
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            lum[i] = l
            total += l
            if i / w < topRows { top += l }
            let c = max(r, g, b) - min(r, g, b)
            chroma += c
            warmth += (r - b) * c
        }
        let n = Double(w * h)
        let luminance = total / n
        let colorfulness = min(1, chroma / n * 2.2)
        let warmthValue = max(-1, min(1, warmth / max(chroma, 0.001) * 1.5))

        let detail = detailGrid(lum, width: w, height: h)
        let (saliency, broad) = attention(image)
        let found = objects(image)
        let subjects = found.isEmpty ? broad : found
        var interest = [Double](repeating: 0, count: PhotoAnalysis.columns * PhotoAnalysis.rows)
        for i in interest.indices {
            // The subject matters most; texture (leaves, waves) still makes text hard to read.
            // Attention is a soft blur around the subject; raising it keeps its peak and
            // lets the surrounding sky or wall count as quiet.
            let attention = pow(saliency.map { $0[i] } ?? 0, 1.8)
            interest[i] = min(1, max(attention, detail[i] * 0.8))
        }

        var mood: [PhotoAnalysis.Mood] = []
        mood.append(luminance >= 0.45 ? .bright : .dark)
        if warmthValue > 0.15 { mood.append(.warm) } else if warmthValue < -0.15 { mood.append(.cool) }
        mood.append(colorfulness > 0.35 ? .vivid : .muted)
        let quiet = Double(interest.filter { $0 < 0.35 }.count) / Double(interest.count)
        mood.append(quiet > 0.5 ? .calm : .busy)

        let brightness = brightnessGrid(lum, width: w, height: h)
        let (mass, light) = massAndLight(brightness, subjects: subjects)
        return PhotoAnalysis(luminance: luminance, topLuminance: top / Double(topRows * w),
                             palette: palette(pixels, count: w * h), colorfulness: colorfulness, warmth: warmthValue,
                             interest: interest, subjects: subjects, mood: mood,
                             aspect: Double(image.width) / Double(max(1, image.height)),
                             brightness: brightness, mass: mass, light: light,
                             horizon: horizon(lum, width: w, height: h))
    }

    // MARK: - Masses and light

    /// How strongly a cell's distance from the median brightness turns into mass or light.
    static let massGain = 1.3
    static let lightGain = 1.3

    /// Mean luminance per grid cell.
    static func brightnessGrid(_ lum: [Double], width w: Int, height h: Int) -> [Double] {
        let cols = PhotoAnalysis.columns, rows = PhotoAnalysis.rows
        var sums = [Double](repeating: 0, count: cols * rows), counts = sums
        for y in 0..<h {
            for x in 0..<w {
                let cell = min(rows - 1, y * rows / h) * cols + min(cols - 1, x * cols / w)
                sums[cell] += lum[y * w + x]
                counts[cell] += 1
            }
        }
        return sums.indices.map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }
    }

    /// Mass: darker than the photo's lighter part and held up by dark neighbours, never
    /// part of a subject. Light: much brighter than the median, plus a cell of glow
    /// around a bright subject (a moon).
    static func massAndLight(_ b: [Double], subjects: [CGRect]) -> (mass: [Double], light: [Double]) {
        let cols = PhotoAnalysis.columns, rows = PhotoAnalysis.rows
        let sorted = b.sorted()
        let median = sorted[b.count / 2]
        // Mass is measured against the photo's lighter part (70th percentile), so a
        // photo that is half forest still sees the forest as ground.
        let reference = sorted[b.count * 7 / 10]
        let raw = b.map { max(0, min(1, (reference - $0) / max(reference, 0.05) * massGain)) }
        var light = b.map { max(0, min(1, ($0 - median) / max(1 - median, 0.05) * lightGain)) }
        func cells(in r: CGRect, grow: Int) -> [Int] {
            let c0 = max(0, Int(r.minX * Double(cols)) - grow), c1 = min(cols - 1, Int(r.maxX * Double(cols) - 0.001) + grow)
            let r0 = max(0, Int(r.minY * Double(rows)) - grow), r1 = min(rows - 1, Int(r.maxY * Double(rows) - 0.001) + grow)
            guard c0 <= c1, r0 <= r1 else { return [] }
            return (r0...r1).flatMap { row in (c0...c1).map { row * cols + $0 } }
        }
        var inSubject = Set<Int>()
        for s in subjects where s.width * s.height < 0.25 {
            let own = cells(in: s, grow: 0)
            inSubject.formUnion(own)
            let mean = own.isEmpty ? 0 : own.map { b[$0] }.reduce(0, +) / Double(own.count)
            if mean > median { for i in cells(in: s, grow: 1) { light[i] = max(light[i], 0.8) } }
        }
        var mass = [Double](repeating: 0, count: b.count)
        for row in 0..<rows {
            for col in 0..<cols {
                let i = row * cols + col
                guard !inSubject.contains(i) else { continue }
                var around: [Double] = []
                if col > 0 { around.append(raw[i - 1]) }
                if col < cols - 1 { around.append(raw[i + 1]) }
                if row > 0 { around.append(raw[i - cols]) }
                if row < rows - 1 { around.append(raw[i + cols]) }
                let support = around.isEmpty ? 0 : around.reduce(0, +) / Double(around.count)
                mass[i] = raw[i] * (0.5 + 0.5 * support)
            }
        }
        return (mass, light)
    }

    /// The pixel row where brightness steps most, if the step runs across most of
    /// the width (≥ 70% of 16 bands). Compares 3 rows above with 3 below.
    static func horizon(_ lum: [Double], width w: Int, height h: Int) -> Double? {
        let bands = PhotoAnalysis.columns
        guard h > 8 else { return nil }
        // Mean per pixel row and band.
        var rowBand = [[Double]](repeating: [Double](repeating: 0, count: bands), count: h)
        for y in 0..<h {
            var sums = [Double](repeating: 0, count: bands), counts = sums
            for x in 0..<w { let bnd = min(bands - 1, x * bands / w); sums[bnd] += lum[y * w + x]; counts[bnd] += 1 }
            rowBand[y] = sums.indices.map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }
        }
        var best: (y: Int, step: Double)?
        for y in 3..<(h - 3) {
            var total = 0.0, strong = 0
            for bnd in 0..<bands {
                let above = (y - 3..<y).map { rowBand[$0][bnd] }.reduce(0, +) / 3
                let below = (y..<y + 3).map { rowBand[$0][bnd] }.reduce(0, +) / 3
                let d = abs(above - below)
                total += d
                if d > 0.1 { strong += 1 }
            }
            guard Double(strong) >= Double(bands) * 0.7 else { continue }
            let step = total / Double(bands)
            if best == nil || step > best!.step { best = (y, step) }
        }
        return best.map { Double($0.y) / Double(h) }
    }

    // MARK: - Pieces

    private static func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    /// Edge density per cell, scaled so a fully textured cell is about 1.
    private static func detailGrid(_ lum: [Double], width w: Int, height h: Int) -> [Double] {
        let cols = PhotoAnalysis.columns, rows = PhotoAnalysis.rows
        var sums = [Double](repeating: 0, count: cols * rows)
        var counts = [Double](repeating: 0, count: cols * rows)
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let gx = lum[y * w + x + 1] - lum[y * w + x - 1]
                let gy = lum[(y + 1) * w + x] - lum[(y - 1) * w + x]
                let cell = min(rows - 1, y * rows / h) * cols + min(cols - 1, x * cols / w)
                sums[cell] += (gx * gx + gy * gy).squareRoot()
                counts[cell] += 1
            }
        }
        return sums.indices.map { counts[$0] > 0 ? min(1, sums[$0] / counts[$0] * 9) : 0 }
    }

    /// Vision's attention map, averaged into the grid, plus its subject boxes.
    private static func attention(_ image: CGImage) -> ([Double]?, [CGRect]) {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first as? VNSaliencyImageObservation else { return (nil, []) }
        let subjects = (observation.salientObjects ?? []).map { o -> CGRect in
            // Vision uses a bottom-left origin.
            let b = o.boundingBox
            return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
        let buffer = observation.pixelBuffer
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return (nil, subjects) }
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<Float>.size
        let values = base.assumingMemoryBound(to: Float.self)
        let cols = PhotoAnalysis.columns, rows = PhotoAnalysis.rows
        var sums = [Double](repeating: 0, count: cols * rows)
        var counts = [Double](repeating: 0, count: cols * rows)
        var peak = 0.0
        for y in 0..<bh {
            for x in 0..<bw {
                let v = Double(values[y * stride + x])
                let cell = min(rows - 1, y * rows / bh) * cols + min(cols - 1, x * cols / bw)
                sums[cell] += v
                counts[cell] += 1
            }
        }
        var grid = sums.indices.map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }
        peak = grid.max() ?? 0
        if peak > 0 { grid = grid.map { $0 / peak } }
        return (grid, subjects)
    }

    /// Separate objects (a moon, a car, a bridge), tighter than the attention box.
    private static func objects(_ image: CGImage) -> [CGRect] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first as? VNSaliencyImageObservation else { return [] }
        return (observation.salientObjects ?? [])
            .filter { $0.confidence > 0.3 }
            .map { o in CGRect(x: o.boundingBox.minX, y: 1 - o.boundingBox.maxY, width: o.boundingBox.width, height: o.boundingBox.height) }
    }

    /// The main colors, by k-means on the small copy; near-duplicates are merged.
    static func palette(_ pixels: [UInt8], count: Int, k: Int = 6) -> [String] {
        var points: [SIMD3<Double>] = []
        points.reserveCapacity(count / 2 + 1)
        for i in Swift.stride(from: 0, to: count, by: 2) {
            let r = Double(pixels[i * 4]), g = Double(pixels[i * 4 + 1]), b = Double(pixels[i * 4 + 2])
            points.append(SIMD3<Double>(r, g, b) / 255)
        }
        guard !points.isEmpty else { return [] }
        // Spread the starting centers along brightness, so runs are repeatable.
        let sorted = points.sorted { $0.sum() < $1.sum() }
        var centers: [SIMD3<Double>] = (0..<k).map { (n: Int) -> SIMD3<Double> in
            let at = (n * 2 + 1) * sorted.count / (k * 2)
            return sorted[min(sorted.count - 1, at)]
        }
        var sizes = [Int](repeating: 0, count: k)
        for _ in 0..<10 {
            var sums = [SIMD3<Double>](repeating: .zero, count: k)
            sizes = [Int](repeating: 0, count: k)
            for p in points {
                var best = 0, bestD = Double.infinity
                for j in 0..<k {
                    let d: SIMD3<Double> = p - centers[j]
                    let dd: Double = (d * d).sum()
                    if dd < bestD { bestD = dd; best = j }
                }
                sums[best] += p
                sizes[best] += 1
            }
            for j in 0..<k where sizes[j] > 0 { centers[j] = sums[j] / Double(sizes[j]) }
        }
        var kept: [(SIMD3<Double>, Int)] = []
        for (c, size) in zip(centers, sizes).sorted(by: { $0.1 > $1.1 }) where size > 0 {
            if let i = kept.firstIndex(where: { let d = $0.0 - c; return (d * d).sum() < 0.012 }) {
                kept[i].1 += size
            } else {
                kept.append((c, size))
            }
        }
        // Keep colors that cover at least 3% of the photo, between 3 and 5 of them.
        let minimum = points.count * 3 / 100
        var chosen = kept.filter { $0.1 >= minimum }
        if chosen.count < 3 { chosen = Array(kept.prefix(3)) }
        var colors = chosen.prefix(5).map(\.0)
        // A nearly single-color photo: add a lighter and a darker shade of its main color.
        if let base = colors.first {
            for t in [0.35, -0.5] where colors.count < 3 {
                colors.append(t > 0 ? base + (SIMD3(repeating: 1) - base) * t : base * (1 + t))
            }
        }
        return colors.map(hex)
    }

    static func hex(_ c: SIMD3<Double>) -> String {
        let v = (c * 255).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255))
        return String(format: "#%02X%02X%02X", Int(v.x.rounded()), Int(v.y.rounded()), Int(v.z.rounded()))
    }
}
