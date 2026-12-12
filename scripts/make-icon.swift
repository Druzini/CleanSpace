// Draws the app icon and writes Assets/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func gradient(_ stops: [(UInt32, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { color($0.0) } as CFArray, locations: stops.map(\.1))!
}

/// A calm dusk over hills with a Dock and two widgets: the product, in four shapes.
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    // Apple's grid: an 824-point tile inside 1024, with a soft shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(px) / 1024), blur: 28 * CGFloat(px) / 1024, color: color(0, 0.35))
    c.addPath(shape); c.setFillColor(color(0x2B1B5A)); c.fillPath()
    c.restoreGState()
    c.addPath(shape); c.clip()
    c.drawLinearGradient(gradient([(0x241A5E, 0), (0x6B3FA0, 0.42), (0xF0708A, 0.74), (0xFFC48A, 1)]),
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 330), options: [.drawsAfterEndLocation])
    c.setFillColor(color(0xFFF1D6)); c.fillEllipse(in: CGRect(x: 412, y: 400, width: 200, height: 200))

    func hill(_ points: [CGPoint], _ stops: [(UInt32, CGFloat)], top: CGFloat) {
        c.saveGState()
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 100, y: 100)); p.addLine(to: points[0])
        for i in stride(from: 1, to: points.count - 1, by: 2) { p.addQuadCurve(to: points[i + 1], control: points[i]) }
        p.addLine(to: CGPoint(x: 924, y: 100)); p.closeSubpath()
        c.addPath(p); c.clip()
        c.drawLinearGradient(gradient(stops), start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: 100), options: [])
        c.restoreGState()
    }
    hill([CGPoint(x: 100, y: 470), CGPoint(x: 290, y: 590), CGPoint(x: 500, y: 450), CGPoint(x: 710, y: 320), CGPoint(x: 924, y: 520)],
         [(0x7A3E8E, 0), (0x3B2470, 1)], top: 560)
    hill([CGPoint(x: 100, y: 330), CGPoint(x: 330, y: 330), CGPoint(x: 560, y: 400), CGPoint(x: 760, y: 455), CGPoint(x: 924, y: 380)],
         [(0x33206B, 0), (0x150E38, 1)], top: 430)

    func panel(_ r: CGRect, _ radius: CGFloat, _ fill: CGColor) {
        c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.setFillColor(fill); c.fillPath()
    }
    panel(CGRect(x: 188, y: 668, width: 168, height: 168), 46, color(0xFFFFFF, 0.92))
    panel(CGRect(x: 388, y: 668, width: 300, height: 168), 46, color(0xFFFFFF, 0.3))
    panel(CGRect(x: 262, y: 164, width: 500, height: 132), 46, color(0xFFFFFF, 0.24))
    for (i, hex) in [UInt32(0xFFFFFF), 0xFFC48A, 0xF0708A, 0x8FB8FF].enumerated() {
        panel(CGRect(x: 288 + CGFloat(i) * 120, y: 186, width: 88, height: 88), 25, color(hex))
    }
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Assets/AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
try? fm.removeItem(at: set)
exit(tool.terminationStatus)
