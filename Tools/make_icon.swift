// SPDX-License-Identifier: GPL-3.0-or-later
// Renders the 7-Zip app icon as vector drawing (CoreGraphics/AppKit).
// Usage: swift Tools/make_icon.swift <variant> <out.png> [size]
// Variants: dark, graphite, light, blue, green, orange, purple, classic, glass.
import AppKit

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "dark"
let outPath = args.count > 2 ? args[2] : "icon.png"
let size = args.count > 3 ? CGFloat(Double(args[3]) ?? 1024) : 1024

/// Squircle (superellipse-like continuous corners) path for the macOS icon body.
func squircle(_ r: CGRect, radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let k: CGFloat = 1.16 // extend corner curves for a continuous look
    let c = radius * k
    let (minX, minY, maxX, maxY) = (r.minX, r.minY, r.maxX, r.maxY)
    p.move(to: CGPoint(x: minX + c, y: minY))
    p.addLine(to: CGPoint(x: maxX - c, y: minY))
    p.addCurve(to: CGPoint(x: maxX, y: minY + c),
               control1: CGPoint(x: maxX - c * 0.28, y: minY), control2: CGPoint(x: maxX, y: minY + c * 0.28))
    p.addLine(to: CGPoint(x: maxX, y: maxY - c))
    p.addCurve(to: CGPoint(x: maxX - c, y: maxY),
               control1: CGPoint(x: maxX, y: maxY - c * 0.28), control2: CGPoint(x: maxX - c * 0.28, y: maxY))
    p.addLine(to: CGPoint(x: minX + c, y: maxY))
    p.addCurve(to: CGPoint(x: minX, y: maxY - c),
               control1: CGPoint(x: minX + c * 0.28, y: maxY), control2: CGPoint(x: minX, y: maxY - c * 0.28))
    p.addLine(to: CGPoint(x: minX, y: minY + c))
    p.addCurve(to: CGPoint(x: minX + c, y: minY),
               control1: CGPoint(x: minX, y: minY + c * 0.28), control2: CGPoint(x: minX + c * 0.28, y: minY))
    p.closeSubpath()
    return p
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

struct Palette {
    var bodyTop: UInt32, bodyBottom: UInt32
    var glossAlpha: CGFloat
    var mark: UInt32          // the "7" and the panel
    var panelText: UInt32     // "zip" on the panel
    var rim: UInt32
    var lightBody = false     // light body: dark outline, lighter shadows
    var border: CGFloat = 0   // solid outline in the mark color (classic)
    var bodyAlpha: CGFloat = 1 // translucent body (glass)
}

let palettes: [String: Palette] = [
    "dark": Palette(bodyTop: 0x3A3A3E, bodyBottom: 0x050506, glossAlpha: 0.16, mark: 0xFFFFFF, panelText: 0x0B0B0D, rim: 0x6A6A70),
    "graphite": Palette(bodyTop: 0x2E3440, bodyBottom: 0x0B0E14, glossAlpha: 0.14, mark: 0xF4F6FA, panelText: 0x1A1F2A, rim: 0x5B6478),
    "light": Palette(bodyTop: 0xFFFFFF, bodyBottom: 0xDADDE2, glossAlpha: 0.0, mark: 0x111113, panelText: 0xFFFFFF, rim: 0xFFFFFF,
                     lightBody: true),
    "blue": Palette(bodyTop: 0x4C8DF6, bodyBottom: 0x16368A, glossAlpha: 0.14, mark: 0xFFFFFF, panelText: 0x16368A, rim: 0x9CC2FF),
    "green": Palette(bodyTop: 0x3CCB7F, bodyBottom: 0x0D5A34, glossAlpha: 0.14, mark: 0xFFFFFF, panelText: 0x0D5A34, rim: 0x9BE7BD),
    "orange": Palette(bodyTop: 0xFFA14A, bodyBottom: 0xB8400C, glossAlpha: 0.14, mark: 0xFFFFFF, panelText: 0x9A3410, rim: 0xFFC79A),
    "purple": Palette(bodyTop: 0xA766F2, bodyBottom: 0x43198A, glossAlpha: 0.14, mark: 0xFFFFFF, panelText: 0x43198A, rim: 0xD2B2FA),
    "classic": Palette(bodyTop: 0xFFFFFF, bodyBottom: 0xF2F2F2, glossAlpha: 0.0, mark: 0x000000, panelText: 0xFFFFFF, rim: 0xFFFFFF,
                       lightBody: true, border: 34),
    "glass": Palette(bodyTop: 0xBFD2E8, bodyBottom: 0x58779C, glossAlpha: 0.4, mark: 0xFFFFFF, panelText: 0x4A6688, rim: 0xFFFFFF,
                     bodyAlpha: 0.78),
]
let pal = palettes[variant] ?? palettes["dark"]!

let S: CGFloat = 1024
let px = Int(size)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
let gctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = gctx
let ctx = gctx.cgContext
ctx.scaleBy(x: size / S, y: size / S)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

// macOS icon grid: 824×824 body centered in 1024, offset slightly up for the shadow.
let body = CGRect(x: 100, y: 112, width: 824, height: 824)
let bodyPath = squircle(body, radius: 185)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(color(pal.bodyBottom, pal.bodyAlpha))
ctx.fillPath()
ctx.restoreGState()
// Glass: the shadow fill above must not show through the translucent body.
if pal.bodyAlpha < 1 {
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setBlendMode(.clear)
    ctx.fillPath()
    ctx.restoreGState()
}

// Body gradient
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(pal.bodyTop, pal.bodyAlpha), color(pal.bodyBottom, pal.bodyAlpha)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

// Soft gloss: a large curved highlight over the upper half (modern, subtle).
if pal.glossAlpha > 0 {
    let gloss = CGMutablePath()
    gloss.move(to: CGPoint(x: body.minX, y: body.maxY))
    gloss.addLine(to: CGPoint(x: body.minX, y: body.midY + 40))
    gloss.addQuadCurve(to: CGPoint(x: body.maxX, y: body.midY + 150), control: CGPoint(x: body.midX, y: body.midY - 40))
    gloss.addLine(to: CGPoint(x: body.maxX, y: body.maxY))
    gloss.closeSubpath()
    ctx.addPath(gloss)
    ctx.clip()
    let g2 = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0xFFFFFF, pal.glossAlpha), color(0xFFFFFF, pal.glossAlpha * 0.25)] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(g2, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
}
ctx.restoreGState()

// Inner rim highlight
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.setStrokeColor(color(pal.rim, pal.lightBody ? 0.0 : 0.55))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()
if pal.lightBody {
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(color(0x000000, 0.10))
    ctx.setLineWidth(2)
    ctx.strokePath()
    ctx.restoreGState()
}
if pal.border > 0 {
    // Classic: a solid frame in the mark color, inside the body edge.
    ctx.saveGState()
    ctx.addPath(squircle(body.insetBy(dx: pal.border / 2, dy: pal.border / 2), radius: 185 - pal.border / 2))
    ctx.setStrokeColor(color(pal.mark))
    ctx.setLineWidth(pal.border)
    ctx.strokePath()
    ctx.restoreGState()
}

// Text helper: draws a string with its glyph bounds fitted into `rect`.
func drawText(_ s: String, font: NSFont, color c: CGColor, in rect: CGRect, rotate: CGFloat = 0) {
    let attr = NSAttributedString(string: s, attributes: [.font: font])
    let line = CTLineCreateWithAttributedString(attr)
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    ctx.saveGState()
    ctx.translateBy(x: rect.midX, y: rect.midY)
    ctx.rotate(by: rotate)
    let w = rotate == 0 ? rect.width : rect.height
    let h = rotate == 0 ? rect.height : rect.width
    let scale = min(w / bounds.width, h / bounds.height)
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -bounds.midX, y: -bounds.midY)
    ctx.setFillColor(c)
    // Fill glyph outlines directly (crisp, no text rendering quirks).
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    for run in runs {
        let n = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: n)
        var positions = [CGPoint](repeating: .zero, count: n)
        CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: n), &positions)
        let attrs = CTRunGetAttributes(run) as! [CFString: Any]
        let runFont = attrs[kCTFontAttributeName] as! CTFont
        for i in 0..<n {
            if let path = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) {
                var t = CGAffineTransform(translationX: positions[i].x, y: positions[i].y)
                if let moved = path.copy(using: &t) { ctx.addPath(moved) }
            }
        }
    }
    ctx.fillPath()
    ctx.restoreGState()
}

let heavy = NSFont.systemFont(ofSize: 400, weight: .black)
let bold = NSFont.systemFont(ofSize: 400, weight: .heavy)

// Layout inside the body: "7" on the left, a vertical panel on the right.
let content = body.insetBy(dx: 100, dy: 140)
let sevenRect = CGRect(x: content.minX, y: content.minY, width: content.width * 0.51, height: content.height)
let panelRect = CGRect(x: content.minX + content.width * 0.59, y: content.minY,
                       width: content.width * 0.41, height: content.height)

// Subtle shadow under marks for depth
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x000000, pal.lightBody ? (pal.border > 0 ? 0.0 : 0.18) : 0.45))
drawText("7", font: heavy, color: color(pal.mark), in: sevenRect)
let panel = CGPath(roundedRect: panelRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
ctx.addPath(panel)
ctx.setFillColor(color(pal.mark))
ctx.fillPath()
ctx.restoreGState()

// "zip" rotated 90° counter-clockwise, reading bottom to top.
let textRect = panelRect.insetBy(dx: panelRect.width * 0.11, dy: panelRect.height * 0.08)
drawText("zip", font: bold, color: color(pal.panelText), in: textRect, rotate: .pi / 2)

NSGraphicsContext.current = nil
let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
