import AppKit

// Finder uses points for its icon positions. Provide 1x and 2x representations.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let frame = NSRect(x: 0, y: 0, width: 620, height: 354)
let ink = NSColor(srgbRed: 0.095, green: 0.116, blue: 0.23, alpha: 1)
let indigo = NSColor(srgbRed: 0.30, green: 0.23, blue: 0.95, alpha: 1)
let azure = NSColor(srgbRed: 0.045, green: 0.52, blue: 0.97, alpha: 1)
let mint = NSColor(srgbRed: 0.23, green: 0.91, blue: 0.68, alpha: 1)

func title(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
    ])
    string.draw(at: NSPoint(x: (frame.width - string.size().width) / 2,
                            y: frame.height - top - string.size().height))
}

for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 620 * scale, pixelsHigh: 354 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    NSColor.white.setFill()
    frame.fill()
    for (point, color) in [(NSPoint(x: -14, y: 366), indigo), (NSPoint(x: 626, y: 357), azure),
                           (NSPoint(x: 610, y: -72), mint)] {
        let gradient = NSGradient(starting: color.withAlphaComponent(0.14), ending: color.withAlphaComponent(0))!
        gradient.draw(fromCenter: point, radius: 0, toCenter: point, radius: 288, options: [])
    }
    title("BadgeBeam", top: 31, size: 28, weight: .bold, color: ink)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 276, y: 188))
    arrow.line(to: NSPoint(x: 344, y: 188))
    arrow.move(to: NSPoint(x: 327, y: 205))
    arrow.line(to: NSPoint(x: 344, y: 188))
    arrow.line(to: NSPoint(x: 327, y: 171))
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 6
    indigo.blended(withFraction: 0.30, of: azure)!.setStroke()
    arrow.stroke()
    title("Drag BadgeBeam to Applications", top: 277, size: 16, weight: .semibold, color: ink)
    title("BadgeBeam を「アプリケーション」にドラッグ", top: 301, size: 12,
          weight: .medium, color: ink.withAlphaComponent(0.72))
    NSGraphicsContext.restoreGraphicsState()
    let file = directory.appendingPathComponent(scale == 1 ? "Install.png" : "Install@2x.png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: file)
}
