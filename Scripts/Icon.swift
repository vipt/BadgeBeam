import AppKit

// All artwork is generated locally at build time. No icon generator ships in the app.
let result = URL(fileURLWithPath: CommandLine.arguments[1])
for pt in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let pixels = pt * multiplier
        let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: canvas)!
        NSGraphicsContext.current = ctx
        let factor = CGFloat(pixels) / 1024
        ctx.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 194, yRadius: 194)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -16)
        shadow.shadowColor = .black.withAlphaComponent(0.23)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.black.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        let violet = NSColor(srgbRed: 0.33, green: 0.19, blue: 0.95, alpha: 1)
        let blue = NSColor(srgbRed: 0.04, green: 0.55, blue: 1, alpha: 1)
        NSGradient(starting: violet, ending: blue)!.draw(in: tile, angle: 50)
        NSColor.white.withAlphaComponent(0.28).setStroke()
        tile.lineWidth = 6
        tile.stroke()
        let ring = NSBezierPath(roundedRect: NSRect(x: 244, y: 288, width: 515, height: 416), xRadius: 82, yRadius: 82)
        NSColor.white.setStroke()
        ring.lineWidth = 63
        ring.stroke()
        let dash = NSBezierPath(roundedRect: NSRect(x: 388, y: 383, width: 227, height: 49), xRadius: 24, yRadius: 24)
        NSColor.white.setFill()
        dash.fill()
        NSColor(srgbRed: 0.12, green: 0.43, blue: 0.99, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 549, y: 532, width: 316, height: 316)).fill()
        NSColor(srgbRed: 0.35, green: 1, blue: 0.77, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 591, y: 574, width: 232, height: 232)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = multiplier == 2 ? "@2x" : ""
        try canvas.representation(using: .png, properties: [:])!.write(to:
            result.appendingPathComponent("icon_\(pt)x\(pt)\(suffix).png"))
    }
}
