// Draws the DMG window background (scripts/make-dmg.sh): "Drag Magic Touch to Applications"
// with an arrow between the two icon positions. Run once and commit the combined Retina TIFF:
//
//     mkdir -p build/bg && swift scripts/dmg/make-background.swift build/bg
//     tiffutil -cathidpicheck build/bg/background.png build/bg/background@2x.png -out scripts/dmg/background.tiff
//
// The window is 640×400 points; the icons sit at (170, 190) and (470, 190) (make-dmg.sh).
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let size = NSSize(width: 640, height: 400)

func render(scale: CGFloat) -> Data? {
    let pixels = NSSize(width: size.width * scale, height: size.height * scale)
    guard
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Background: a soft vertical gradient.
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.97, green: 0.97, blue: 0.99, alpha: 1),
        ending: NSColor(calibratedRed: 0.90, green: 0.92, blue: 0.96, alpha: 1))
    gradient?.draw(in: NSRect(origin: .zero, size: size), angle: 90)

    // Title.
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let title = NSAttributedString(
        string: "Drag Magic Touch to Applications",
        attributes: [
            .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1), .paragraphStyle: style,
        ])
    title.draw(in: NSRect(x: 0, y: size.height - 80, width: size.width, height: 34))

    // Arrow between the icons (y is flipped: Finder's 190 from the top is 210 from the bottom).
    let y: CGFloat = 210
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 250, y: y))
    arrow.line(to: NSPoint(x: 385, y: y))
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.95, alpha: 0.85).setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 395, y: y))
    head.line(to: NSPoint(x: 372, y: y + 16))
    head.line(to: NSPoint(x: 372, y: y - 16))
    head.close()
    NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.95, alpha: 0.85).setFill()
    head.fill()

    let footer = NSAttributedString(
        string: "Then open Magic Touch and allow Accessibility when asked.",
        attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(calibratedWhite: 0.35, alpha: 1),
            .paragraphStyle: style,
        ])
    footer.draw(in: NSRect(x: 0, y: 40, width: size.width, height: 20))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (scale, name) in [(CGFloat(1), "background.png"), (CGFloat(2), "background@2x.png")] {
    guard let data = render(scale: scale) else { fatalError("could not render \(name)") }
    try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    print("wrote \(output)/\(name)")
}
