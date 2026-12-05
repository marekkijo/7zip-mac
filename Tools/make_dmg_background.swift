// SPDX-License-Identifier: GPL-3.0-or-later
// Renders the background of the DMG window: a light gradient, an arrow from the
// app (left) to Applications (right) and a short hint. Tools/release.sh places
// the icons over it (centers at x 165 and 495, y 175 from the top, 660 × 400 pt).
// Usage: swift Tools/make_dmg_background.swift <out.png> [scale]
import AppKit

let args = CommandLine.arguments
let outPath = args.count > 1 ? args[1] : "background.png"
let scale = args.count > 2 ? CGFloat(Double(args[2]) ?? 1) : 1
let width: CGFloat = 660, height: CGFloat = 400

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

let px = (Int(width * scale), Int(height * scale))
guard let ctx = CGContext(data: nil, width: px.0, height: px.1, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.scaleBy(x: scale, y: scale)

// Background: soft graphite-tinted gradient, lighter at the top.
let gradient = CGGradient(colorsSpace: nil, colors: [color(0xF7F8FA), color(0xE4E7EC)] as CFArray,
                          locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])

// Arrow between the two icons (CG origin is bottom-left; icons sit 175 pt from the top).
let y = height - 175
ctx.setStrokeColor(color(0x8A929E))
ctx.setFillColor(color(0x8A929E))
ctx.setLineWidth(6)
ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 268, y: y))
ctx.addLine(to: CGPoint(x: 372, y: y))
ctx.strokePath()
ctx.move(to: CGPoint(x: 394, y: y))
ctx.addLine(to: CGPoint(x: 364, y: y + 17))
ctx.addLine(to: CGPoint(x: 364, y: y - 17))
ctx.closePath()
ctx.fillPath()

// Hint under the icons.
let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.current = ns
let style = NSMutableParagraphStyle()
style.alignment = .center
let hint = NSAttributedString(string: "Drag 7-Zip to Applications to install", attributes: [
    .font: NSFont.systemFont(ofSize: 15, weight: .medium),
    .foregroundColor: NSColor(cgColor: color(0x5B6370))!,
    .paragraphStyle: style,
])
hint.draw(in: CGRect(x: 0, y: 70, width: width, height: 24))
NSGraphicsContext.current = nil

guard let image = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, "public.png" as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
