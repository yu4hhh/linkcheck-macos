// Generates the LinkCheck app icon.
// Usage: xcrun swift Scripts/make_icon.swift <iconset-dir> [master-1024.png]

import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    fputs("usage: make_icon.swift <iconset-dir> [master-1024.png]\n", stderr)
    exit(1)
}
let iconsetURL = URL(fileURLWithPath: arguments[1], isDirectory: true)
let fm = FileManager.default
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
if arguments.count >= 3 {
    let masterURL = URL(fileURLWithPath: arguments[2])
    try fm.createDirectory(at: masterURL.deletingLastPathComponent(), withIntermediateDirectories: true)
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: alpha)
}

func drawIcon() {
    let inset: CGFloat = 56
    let tile = NSRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 188, yRadius: 188)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.set()
    color(0x0A6F66).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    if let gradient = NSGradient(starting: color(0x3ADBBE), ending: color(0x0A6A62)) {
        gradient.draw(in: shape, angle: -52)
    }

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    if let glow = NSGradient(starting: NSColor.white.withAlphaComponent(0.26),
                             ending: NSColor.white.withAlphaComponent(0)) {
        glow.draw(fromCenter: NSPoint(x: 330, y: 820), radius: 0,
                  toCenter: NSPoint(x: 360, y: 790), radius: 470, options: [])
    }
    // Faint diagonal band adds depth without hurting legibility at 16 px.
    let band = NSBezierPath()
    band.move(to: NSPoint(x: 80, y: 420))
    band.line(to: NSPoint(x: 640, y: 1000))
    band.line(to: NSPoint(x: 900, y: 1000))
    band.line(to: NSPoint(x: 80, y: 160))
    band.close()
    NSColor.white.withAlphaComponent(0.055).setFill()
    band.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Ring
    let center = NSPoint(x: 512, y: 512)
    let radius: CGFloat = 236
    let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2))
    ring.lineWidth = 70
    NSColor.white.setStroke()
    ring.stroke()

    // Inner subtle fill
    let inner = NSBezierPath(ovalIn: NSRect(x: center.x - radius + 36, y: center.y - radius + 36,
                                            width: (radius - 36) * 2, height: (radius - 36) * 2))
    NSColor.white.withAlphaComponent(0.10).setFill()
    inner.fill()

    // Check mark
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 394, y: 512))
    check.line(to: NSPoint(x: 476, y: 428))
    check.line(to: NSPoint(x: 636, y: 604))
    check.lineWidth = 88
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    NSColor.white.setStroke()
    check.stroke()
}

func render(px: Int) -> Data {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else {
        fatalError("Could not allocate bitmap")
    }
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    return data
}

let variants: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in variants {
    let data = render(px: px)
    try data.write(to: iconsetURL.appendingPathComponent(name))
    if name == "icon_512x512@2x.png", arguments.count >= 3 {
        try data.write(to: URL(fileURLWithPath: arguments[2]))
    }
}
print("Wrote \(variants.count) icon files to \(iconsetURL.path)")
