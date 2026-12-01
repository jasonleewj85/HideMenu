// Renders an illustrative (not a real screen capture) animation of HideMenu's behaviour.
// Usage: swift docs/make_demo.swift   (needs ffmpeg)  ->  docs/demo.gif
import AppKit

let outDir = "/tmp/hidemenu_frames"
try? FileManager.default.removeItem(atPath: outDir)
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let scale: CGFloat = 2
let size = NSSize(width: 520, height: 120)

func symbol(_ name: String, _ pt: CGFloat = 15) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: pt, weight: .regular)
        .applying(.init(paletteColors: [.white]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
}

func render(hidden: Bool, caption: String, file: String) {
    let w = Int(size.width * scale), h = Int(size.height * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: scale, y: scale)

    NSColor(calibratedRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()

    // Menu bar strip
    let bar = NSRect(x: 10, y: 62, width: size.width - 20, height: 36)
    NSColor(calibratedWhite: 0.14, alpha: 0.96).setFill()
    NSBezierPath(roundedRect: bar, xRadius: 8, yRadius: 8).fill()

    // Items laid out right to left
    var x = bar.maxX - 14
    func place(_ img: NSImage) {
        x -= img.size.width
        img.draw(at: NSPoint(x: x, y: bar.midY - img.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
        x -= 14
    }
    func placeText(_ s: String) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]
        let t = NSAttributedString(string: s, attributes: attrs)
        x -= t.size().width
        t.draw(at: NSPoint(x: x, y: bar.midY - t.size().height / 2))
        x -= 14
    }
    placeText("Tue 11:45")
    place(symbol("battery.100"))
    place(symbol("wifi"))
    // Toggle sits left of the revealed icons, mimicking the default Chevron icon
    if !hidden {
        for name in ["cloud.fill", "music.note", "message.fill"] { place(symbol(name)) }
    }
    place(symbol(hidden ? "chevron.left" : "chevron.right", 14))

    // Caption
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium),
                                                .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1)]
    let t = NSAttributedString(string: caption, attributes: attrs)
    t.draw(at: NSPoint(x: (size.width - t.size().width) / 2, y: 22))
    NSGraphicsContext.restoreGraphicsState()

    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
}

render(hidden: false, caption: "Shown: all icons visible. Click › to hide", file: "a")
render(hidden: true, caption: "Hidden: chosen apps are tucked away. Click ‹ to show", file: "b")

let list = "\(outDir)/list.txt"
try "file 'a.png'\nduration 1.8\nfile 'b.png'\nduration 1.8\nfile 'a.png'\nduration 0.1\n"
    .write(toFile: list, atomically: true, encoding: .utf8)

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
let out = CommandLine.arguments.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path } ?? "docs"
p.arguments = ["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", list,
               "-vf", "split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse", "-loop", "0", "\(out)/demo.gif"]
try p.run(); p.waitUntilExit()
print("done", p.terminationStatus)
