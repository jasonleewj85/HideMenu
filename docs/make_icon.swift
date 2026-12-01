// Draws the HideMenu app icon and builds Resources/AppIcon.icns.
// Usage: swift docs/make_icon.swift   (run from the repo root)
import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Background tile (macOS icon grid: 824pt tile centred in 1024)
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
NSColor.black.setFill(); tilePath.fill()
ctx.restoreGState()
NSGradient(colors: [NSColor(calibratedRed: 0.38, green: 0.55, blue: 1.0, alpha: 1),
                    NSColor(calibratedRed: 0.30, green: 0.20, blue: 0.85, alpha: 1)])!
    .draw(in: tilePath, angle: -90)

// Menu bar strip
let bar = NSRect(x: 190, y: 400, width: 644, height: 224)
let barPath = NSBezierPath(roundedRect: bar, xRadius: 70, yRadius: 70)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
NSColor.white.withAlphaComponent(0.96).setFill(); barPath.fill()
ctx.restoreGState()

// Icons fading out toward the left = being hidden
let r: CGFloat = 38
for (i, alpha) in [0.18, 0.4, 0.75].enumerated() {
    NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.40, alpha: alpha).setFill()
    let cx = bar.minX + 110 + CGFloat(i) * 120
    NSBezierPath(ovalIn: NSRect(x: cx - r, y: bar.midY - r, width: r * 2, height: r * 2)).fill()
}

// Toggle chevron
let cfg = NSImage.SymbolConfiguration(pointSize: 150, weight: .bold)
    .applying(.init(paletteColors: [NSColor(calibratedRed: 0.30, green: 0.30, blue: 0.95, alpha: 1)]))
let chev = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
chev.draw(at: NSPoint(x: bar.maxX - 70 - chev.size.width, y: bar.midY - chev.size.height / 2),
          from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()

let master = rep.representation(using: .png, properties: [:])!
let iconset = "/tmp/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
let image = NSImage(data: master)!

func write(_ px: Int, _ name: String) throws {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    NSGraphicsContext.current!.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(iconset)/\(name).png"))
}
for base in [16, 32, 128, 256, 512] {
    try write(base, "icon_\(base)x\(base)")
    try write(base * 2, "icon_\(base)x\(base)@2x")
}
try FileManager.default.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
try master.write(to: URL(fileURLWithPath: "docs/icon.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print("done", p.terminationStatus)
