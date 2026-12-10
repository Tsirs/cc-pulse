import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outDir = CommandLine.arguments[1]
let fm = FileManager.default
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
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
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225

    // Squircle background gradient
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.13, green: 0.16, blue: 0.23, alpha: 1.0),
        CGColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    }

    // Subtle radial top highlight
    let glowColors = [
        CGColor(red: 0.30, green: 0.65, blue: 1.0, alpha: 0.22),
        CGColor(red: 0.30, green: 0.65, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.88),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.88),
            endRadius: rect.width * 0.65,
            options: []
        )
    }
    cg.restoreGState()

    // Specular border
    cg.addPath(bgPath)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    cg.setLineWidth(max(1, s * 0.014))
    cg.strokePath()

    // Concentric quota rings
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let rings: [(radius: CGFloat, startDeg: CGFloat, endDeg: CGFloat, color: CGColor)] = [
        (rect.width * 0.33, 90, -170, CGColor(red: 0.16, green: 0.82, blue: 0.58, alpha: 1.0)),
        (rect.width * 0.23, 90, -110, CGColor(red: 0.31, green: 0.58, blue: 1.0, alpha: 1.0)),
        (rect.width * 0.13, 90, -60,  CGColor(red: 0.90, green: 0.52, blue: 0.35, alpha: 1.0))
    ]

    let lw = rect.width * 0.068
    for r in rings {
        // Track
        cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
        cg.setLineWidth(lw)
        cg.addArc(center: center, radius: r.radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        cg.strokePath()

        // Active arc
        cg.setStrokeColor(r.color)
        cg.setLineWidth(lw)
        cg.setLineCap(.round)
        cg.addArc(
            center: center,
            radius: r.radius,
            startAngle: r.startDeg * .pi / 180,
            endAngle: r.endDeg * .pi / 180,
            clockwise: true
        )
        cg.strokePath()
    }

    // Center luminous dot
    let dotR = rect.width * 0.042
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
    cg.fillEllipse(in: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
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

for (name, px) in sizes {
    if let png = renderIcon(pixelSize: px) {
        let dest = (outDir as NSString).appendingPathComponent(name)
        try png.write(to: URL(fileURLWithPath: dest))
    }
}
