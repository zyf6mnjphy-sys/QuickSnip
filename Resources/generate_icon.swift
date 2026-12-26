import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}
let iconsetDir = args[1]
try FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let radius = size * 0.22

    // Rounded squircle-like background with vibrant cyan-blue gradient
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.04, green: 0.52, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.00, green: 0.78, blue: 0.96, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: size, y: size),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle viewfinder crop brackets
    let cropRect = rect.insetBy(dx: size * 0.25, dy: size * 0.25)
    let cornerLen = size * 0.14
    let strokeW = max(2.0, size * 0.055)

    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(strokeW)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Four corners
    let corners: [(CGPoint, CGPoint, CGPoint)] = [
        (CGPoint(x: cropRect.minX, y: cropRect.maxY - cornerLen), CGPoint(x: cropRect.minX, y: cropRect.maxY), CGPoint(x: cropRect.minX + cornerLen, y: cropRect.maxY)),
        (CGPoint(x: cropRect.maxX - cornerLen, y: cropRect.maxY), CGPoint(x: cropRect.maxX, y: cropRect.maxY), CGPoint(x: cropRect.maxX, y: cropRect.maxY - cornerLen)),
        (CGPoint(x: cropRect.minX, y: cropRect.minY + cornerLen), CGPoint(x: cropRect.minX, y: cropRect.minY), CGPoint(x: cropRect.minX + cornerLen, y: cropRect.minY)),
        (CGPoint(x: cropRect.maxX - cornerLen, y: cropRect.minY), CGPoint(x: cropRect.maxX, y: cropRect.minY), CGPoint(x: cropRect.maxX, y: cropRect.minY + cornerLen))
    ]
    for (p1, p2, p3) in corners {
        ctx.beginPath()
        ctx.move(to: p1)
        ctx.addLine(to: p2)
        ctx.addLine(to: p3)
        ctx.strokePath()
    }

    // Center dashed selection square
    let innerRect = rect.insetBy(dx: size * 0.37, dy: size * 0.37)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.fill(innerRect)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    ctx.setLineWidth(max(1.0, size * 0.028))
    ctx.stroke(innerRect)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    if let data = renderIcon(pixelSize: px) {
        let outURL = URL(fileURLWithPath: iconsetDir).appendingPathComponent(name)
        try data.write(to: outURL)
    }
}
