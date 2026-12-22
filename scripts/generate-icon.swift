#!/usr/bin/env swift
import Cocoa
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("Usage: generate-icon.swift <output.iconset>")
    exit(1)
}
let iconsetPath = args[1]
try FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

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

enum IconError: Error { case renderingFailed(Int) }

func renderIcon(size: Int) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.renderingFailed(size) }

    // Work in a 1024 pt canvas, with the origin at the top left.
    let scale = CGFloat(size) / 1024
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: size == 16 ? 0 : -5 * .pi / 180)
    ctx.translateBy(x: -512, y: -512)
    let yellow = CGColor(srgbRed: 253/255, green: 200/255, blue: 0, alpha: 1)
    let paper = CGColor(srgbRed: 1, green: 0.965, blue: 0.79, alpha: 1)
    let ink = CGColor(gray: 0, alpha: 1)
    let small = size <= 32
    let stroke: CGFloat = size == 16 ? 58 : small ? 40 : 32
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(stroke)

    func paint(_ path: CGPath, _ color: CGColor, outline: Bool = false) {
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.drawPath(using: outline ? .fillStroke : .fill)
    }

    // The backing keeps its continuous corners even where the sticker curls up.
    func sticker(folded: Bool) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 382, y: 106))
        path.addLine(to: CGPoint(x: 596, y: 106))
        path.addCurve(to: CGPoint(x: 872, y: 382), control1: CGPoint(x: 815, y: 106), control2: CGPoint(x: 872, y: 163))
        if folded {
            path.addLine(to: CGPoint(x: 872, y: 622))
            path.addCurve(to: CGPoint(x: 626, y: 872), control1: CGPoint(x: 872, y: 711), control2: CGPoint(x: 715, y: 872))
        } else {
            path.addLine(to: CGPoint(x: 872, y: 596))
            path.addCurve(to: CGPoint(x: 596, y: 872), control1: CGPoint(x: 872, y: 815), control2: CGPoint(x: 815, y: 872))
        }
        path.addLine(to: CGPoint(x: 382, y: 872))
        path.addCurve(to: CGPoint(x: 106, y: 596), control1: CGPoint(x: 163, y: 872), control2: CGPoint(x: 106, y: 815))
        path.addLine(to: CGPoint(x: 106, y: 382))
        path.addCurve(to: CGPoint(x: 382, y: 106), control1: CGPoint(x: 106, y: 163), control2: CGPoint(x: 163, y: 106))
        path.closeSubpath()
        return path
    }

    ctx.saveGState()
    ctx.translateBy(x: 42, y: 54)
    paint(sticker(folded: false), ink, outline: true)
    ctx.restoreGState()
    paint(sticker(folded: !small), yellow, outline: true)
    if !small {
        let fold = CGMutablePath()
        fold.move(to: CGPoint(x: 626, y: 872))
        fold.addCurve(to: CGPoint(x: 872, y: 622), control1: CGPoint(x: 735, y: 857), control2: CGPoint(x: 601, y: 678))
        fold.addCurve(to: CGPoint(x: 626, y: 872), control1: CGPoint(x: 872, y: 711), control2: CGPoint(x: 715, y: 872))
        fold.closeSubpath()
        paint(fold, paper, outline: true)
    }

    // A wide drive with a curved separation between the lid and the front panel.
    if !small { ctx.translateBy(x: -8, y: -12) }
    let lid = CGMutablePath()
    lid.move(to: CGPoint(x: 247, y: 486))
    lid.addLine(to: CGPoint(x: 317, y: 338))
    lid.addQuadCurve(to: CGPoint(x: 401, y: 285), control: CGPoint(x: 340, y: 285))
    lid.addLine(to: CGPoint(x: 577, y: 285))
    lid.addQuadCurve(to: CGPoint(x: 661, y: 338), control: CGPoint(x: 638, y: 285))
    lid.addLine(to: CGPoint(x: 731, y: 486))
    lid.addQuadCurve(to: CGPoint(x: 628, y: 460), control: CGPoint(x: 697, y: 460))
    lid.addLine(to: CGPoint(x: 350, y: 460))
    lid.addQuadCurve(to: CGPoint(x: 247, y: 486), control: CGPoint(x: 281, y: 460))
    lid.closeSubpath()
    paint(lid, ink)

    let frontY: CGFloat = small ? 518 : 492
    paint(CGPath(roundedRect: CGRect(x: 230, y: frontY, width: 518, height: 190),
                 cornerWidth: 94, cornerHeight: 94, transform: nil), ink)
    let count = size == 16 ? 2 : small ? 3 : 4
    let width: CGFloat = size == 16 ? 62 : small ? 44 : 33
    for i in 0..<count {
        let x = 660 - width - CGFloat(i) * width * 1.65
        paint(CGPath(roundedRect: CGRect(x: x, y: frontY + 54, width: width, height: 82),
                     cornerWidth: width/2, cornerHeight: width/2, transform: nil), yellow)
    }

    guard let image = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw IconError.renderingFailed(size) }
    return png
}

for (filename, size) in sizes {
    let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try renderIcon(size: size).write(to: url)
}
