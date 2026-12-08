// Renders Resources/AppIcon.icns: a greyscale star on a black rounded-square tile.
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

    // Five-point star, slightly rounded joins.
    let c = CGPoint(x: 512 * u, y: 500 * u), outer = 300 * u, inner = outer * 0.42
    let star = CGMutablePath()
    for i in 0..<10 {
        let r = i % 2 == 0 ? outer : inner
        let a = CGFloat.pi / 2 + CGFloat(i) * .pi / 5
        let p = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        i == 0 ? star.move(to: p) : star.addLine(to: p)
    }
    star.closeSubpath()
    let shape = star.union(star.copy(strokingWithWidth: 28 * u, lineCap: .round, lineJoin: .round, miterLimit: 1))

    // Faint glow, then the grey gradient fill.
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 60 * u, color: NSColor(white: 1, alpha: 0.18).cgColor)
    ctx.addPath(shape); ctx.setFillColor(NSColor(white: 0.75, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let fill = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                          colors: [NSColor(white: 0.96, alpha: 1).cgColor, NSColor(white: 0.55, alpha: 1).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(fill, start: CGPoint(x: 0, y: c.y + outer), end: CGPoint(x: 0, y: c.y - outer), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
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
