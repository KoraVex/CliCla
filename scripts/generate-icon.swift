#!/usr/bin/env swift
import Cocoa
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("Usage: generate-icon.swift <output.iconset>")
    exit(1)
}
let iconsetPath = args[1]
try? FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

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

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: size, height: size,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Deep slate-indigo to electric teal gradient background
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colors = [
        CGColor(red: 0.07, green: 0.11, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.11, green: 0.28, blue: 0.48, alpha: 1.0),
        CGColor(red: 0.12, green: 0.56, blue: 0.62, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle glass highlight arc at top
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.09))
    ctx.fillEllipse(in: CGRect(x: rect.minX - rect.width * 0.1, y: rect.midY, width: rect.width * 1.2, height: rect.height * 0.8))
    ctx.restoreGState()

    // Crisp minimalist storage ring + clean sparkle glyph
    let center = CGPoint(x: s / 2, y: s / 2)
    let ringR = rect.width * 0.29
    let strokeW = max(1.5, s * 0.068)

    // Background track ring
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(strokeW)
    ctx.addArc(center: center, radius: ringR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Active cleaned arc (270 deg)
    ctx.setStrokeColor(CGColor(red: 0.45, green: 0.96, blue: 0.85, alpha: 1.0))
    ctx.setLineWidth(strokeW)
    ctx.setLineCap(.round)
    ctx.addArc(center: center, radius: ringR, startAngle: .pi * 0.25, endAngle: .pi * 1.65, clockwise: false)
    ctx.strokePath()

    // 4-point AI sparkle star in the upper-right opening of the ring
    let starCenter = CGPoint(x: center.x + ringR * 0.62, y: center.y + ringR * 0.62)
    let starR = rect.width * 0.14
    let innerR = starR * 0.30
    let star = CGMutablePath()
    for i in 0..<8 {
        let angle = CGFloat(i) * (.pi / 4.0)
        let r = (i % 2 == 0) ? starR : innerR
        let pt = CGPoint(x: starCenter.x + cos(angle) * r, y: starCenter.y + sin(angle) * r)
        if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
    }
    star.closeSubpath()
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.addPath(star)
    ctx.fillPath()

    guard let cgImg = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    return rep.representation(using: .png, properties: [:])
}

for (filename, sz) in sizes {
    if let png = renderIcon(size: sz) {
        let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
        try? png.write(to: url)
    }
}
print("Generated iconset at \(iconsetPath)")
