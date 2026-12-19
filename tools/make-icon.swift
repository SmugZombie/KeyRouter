// Draws KeyRouter's app icon and writes Resources/AppIcon.icns.
// Run from the project folder:  swift tools/make-icon.swift
//
// The design: a dark rounded square with two keycaps. A dashed arrow routes the dim key at the lower left
// to the bright key at the upper right: one key in, another key out.

import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func drawIcon(_ ctx: CGContext) {
    // Drawn on a 1024 grid; the caller scales the context.
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // Background tile, inset to Apple's icon grid (824 pt body, ~185 pt corner radius).
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0x1B2340))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: rgb, colors: [color(0x2A3A78), color(0x141A33)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])
    // Soft glow behind the bright key.
    let glow = CGGradient(colorsSpace: rgb, colors: [color(0x5EE6D0, 0.35), color(0x5EE6D0, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 640, y: 640), startRadius: 0,
                           endCenter: CGPoint(x: 640, y: 640), endRadius: 330, options: [])
    ctx.restoreGState()

    func keycap(center: CGPoint, size: CGFloat, top: UInt32, side: UInt32, face: UInt32, glyph: String, glyphColor: NSColor) {
        let base = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        let r = size * 0.2
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.06), blur: size * 0.12, color: color(0x000000, 0.45))
        ctx.addPath(CGPath(roundedRect: base, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.setFillColor(color(side))
        ctx.fillPath()
        ctx.restoreGState()
        // Top face, raised toward the upper edge like a real keycap.
        let faceRect = base.insetBy(dx: size * 0.09, dy: size * 0.09).offsetBy(dx: 0, dy: size * 0.045)
        let fr = size * 0.14
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: faceRect, cornerWidth: fr, cornerHeight: fr, transform: nil))
        ctx.clip()
        let g = CGGradient(colorsSpace: rgb, colors: [color(top), color(face)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: faceRect.midX, y: faceRect.maxY),
                               end: CGPoint(x: faceRect.midX, y: faceRect.minY), options: [])
        ctx.restoreGState()

        let font = NSFont.systemFont(ofSize: size * 0.42, weight: .semibold)
        let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: glyphColor])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textPosition = CGPoint(x: faceRect.midX - bounds.midX, y: faceRect.midY - bounds.midY)
        CTLineDraw(line, ctx)
    }

    // Source key: dim, lower left.
    keycap(center: CGPoint(x: 360, y: 360), size: 250, top: 0x55618A, side: 0x2B3352, face: 0x3E4870,
           glyph: "A", glyphColor: NSColor(white: 1, alpha: 0.55))

    // Routing arrow: a dashed curve from the source key to the target key.
    let start = CGPoint(x: 360, y: 505)
    let end = CGPoint(x: 462, y: 640)
    ctx.saveGState()
    ctx.setStrokeColor(color(0x5EE6D0))
    ctx.setLineWidth(30)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [1, 52])
    ctx.move(to: start)
    ctx.addQuadCurve(to: end, control: CGPoint(x: 360, y: 640))
    ctx.strokePath()
    ctx.restoreGState()
    // Arrowhead pointing right, into the target key.
    ctx.saveGState()
    ctx.setFillColor(color(0x5EE6D0))
    ctx.move(to: CGPoint(x: end.x + 26, y: end.y))
    ctx.addLine(to: CGPoint(x: end.x - 30, y: end.y + 40))
    ctx.addLine(to: CGPoint(x: end.x - 30, y: end.y - 40))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()

    // Target key: bright, upper right.
    keycap(center: CGPoint(x: 660, y: 640), size: 300, top: 0xFFFFFF, side: 0x9FB3C8, face: 0xDCE6F0,
           glyph: "⌘", glyphColor: NSColor(srgbRed: 0x1E / 255, green: 0x2A / 255, blue: 0x55 / 255, alpha: 1))
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gc
    let ctx = gc.cgContext
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    drawIcon(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try png(size: 1024).write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon-1024.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try p.run()
p.waitUntilExit()
guard p.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote Resources/AppIcon.icns")
