// Renders Resources/AppIcon.icns: a distant greyscale star (glow + diffraction spikes) on a black tile.
// Usage: swift scripts/make-icon.swift  (run from the repo root)
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px), u = s / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824pt tile inset 100pt, ~185pt corner radius, soft drop shadow.
    let tile = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u, color: NSColor(white: 0, alpha: 0.45).cgColor)
    ctx.addPath(tilePath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                        colors: [NSColor(white: 0.13, alpha: 1).cgColor, NSColor(white: 0.0, alpha: 1).cgColor] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    let gray = CGColorSpaceCreateDeviceGray()
    func glow(_ p: CGPoint, _ radius: CGFloat, _ stops: [(CGFloat, CGFloat, CGFloat)]) {
        // stops: (location, white, alpha)
        let g = CGGradient(colorsSpace: gray,
                           colors: stops.map { NSColor(white: $0.1, alpha: $0.2).cgColor } as CFArray,
                           locations: stops.map(\.0))!
        ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }
    // Thin spike that tapers to nothing at both ends, fading with distance.
    func spike(_ p: CGPoint, angle: CGFloat, length: CGFloat, width: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: angle)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -length, y: 0))
        path.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: 0, y: width))
        path.addQuadCurve(to: CGPoint(x: -length, y: 0), control: CGPoint(x: 0, y: -width))
        ctx.addPath(path); ctx.clip()
        let g = CGGradient(colorsSpace: gray,
                           colors: [NSColor(white: 1, alpha: alpha).cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray,
                           locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: length, options: [])
        ctx.restoreGState()
    }

    // Faint background field, fixed positions so the icon is deterministic.
    let field: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (230, 760, 3.0, 0.55), (300, 300, 2.2, 0.40), (760, 820, 2.6, 0.45), (820, 360, 3.2, 0.50),
        (180, 520, 1.8, 0.30), (640, 210, 2.0, 0.35), (420, 850, 1.6, 0.30), (870, 600, 1.8, 0.30),
        (360, 640, 1.4, 0.25), (690, 690, 1.5, 0.25), (560, 330, 1.3, 0.20), (250, 180, 1.6, 0.25),
    ]
    for (x, y, r, a) in field where u * r * 2 >= 1 || px >= 256 {
        glow(CGPoint(x: x * u, y: y * u), r * 2.5 * u, [(0, 1, a), (0.35, 0.9, a * 0.5), (1, 0.8, 0)])
    }

    // The star: wide soft halo, diffraction spikes, bright core.
    let c = CGPoint(x: 512 * u, y: 512 * u)
    glow(c, 360 * u, [(0, 0.95, 0.48), (0.25, 0.8, 0.18), (1, 0.6, 0)])
    spike(c, angle: 0, length: 340 * u, width: max(9 * u, 1.2), alpha: 0.95)
    spike(c, angle: .pi / 2, length: 340 * u, width: max(9 * u, 1.2), alpha: 0.95)
    spike(c, angle: .pi / 4, length: 150 * u, width: max(5 * u, 0.8), alpha: 0.45)
    spike(c, angle: -.pi / 4, length: 150 * u, width: max(5 * u, 0.8), alpha: 0.45)
    glow(c, 150 * u, [(0, 1, 1), (0.2, 1, 0.97), (0.45, 0.95, 0.5), (1, 0.85, 0)])
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try! render(1024).write(to: URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "AppIcon-preview.png"))
print("Wrote Resources/AppIcon.icns")
