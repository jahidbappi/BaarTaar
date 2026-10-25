// Draws BaarTaar's 1024×1024 app icon. Usage: swift make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.dropFirst().first ?? "icon.png"

let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
    // macOS icon grid: the squircle sits inside a 100pt margin.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.black.setFill()
    squircle.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    NSGradient(colors: [
        NSColor(srgbRed: 0.17, green: 0.15, blue: 0.42, alpha: 1),
        NSColor(srgbRed: 0.37, green: 0.36, blue: 0.90, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.39, blue: 0.51, alpha: 1),
    ])!.draw(in: squircle, angle: -60)

    // The menu bar strip.
    let bar = NSBezierPath(roundedRect: NSRect(x: 170, y: 300, width: 684, height: 130), xRadius: 65, yRadius: 65)
    NSColor.white.withAlphaComponent(0.18).setFill()
    bar.fill()

    // Hidden items fading out on the left, a chevron divider, and bright visible items.
    let hidden: [(CGFloat, CGFloat)] = [(235, 0.22), (325, 0.38)]
    for (x, alpha) in hidden {
        NSColor.white.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 26, y: 339, width: 52, height: 52)).fill()
    }
    let chevron = NSBezierPath()
    chevron.move(to: NSPoint(x: 445, y: 325))
    chevron.line(to: NSPoint(x: 405, y: 365))
    chevron.line(to: NSPoint(x: 445, y: 405))
    chevron.lineWidth = 22
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    NSColor.white.setStroke()
    chevron.stroke()
    for x: CGFloat in [530, 630, 730] {
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 30, y: 335, width: 60, height: 60), xRadius: 16, yRadius: 16).fill()
    }

    // The "drink" — three stacked bars, a nod to the bar in BaarTaar.
    let widths: [CGFloat] = [520, 400, 280]
    for (i, w) in widths.enumerated() {
        let y = 520 + CGFloat(i) * 100
        NSColor.white.withAlphaComponent(0.92 - CGFloat(i) * 0.2).setFill()
        NSBezierPath(roundedRect: NSRect(x: 512 - w / 2, y: y, width: w, height: 56), xRadius: 28, yRadius: 28).fill()
    }
    return true
}

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
else { fatalError("Could not render icon") }
try! png.write(to: URL(fileURLWithPath: output))
