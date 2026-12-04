// SPDX-License-Identifier: GPL-3.0-or-later
// Renders the Finder context-menu icon: a monochrome template image (rounded
// square with "7z" knocked out), so macOS tints it like the other menu icons.
// Usage: swift Tools/make_menu_icon.swift <out.png> <pixels>   (16 and 32)
import AppKit

let out = CommandLine.arguments[1]
let px = Int(CommandLine.arguments[2]) ?? 16
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let s = CGFloat(px) / 16
ctx.scaleBy(x: s, y: s)
let box = CGRect(x: 1, y: 1.5, width: 14, height: 13)
ctx.addPath(CGPath(roundedRect: box, cornerWidth: 3.2, cornerHeight: 3.2, transform: nil))
ctx.setFillColor(.black)
ctx.fillPath()

// Knock out "7z".
let font = NSFont.systemFont(ofSize: 100, weight: .heavy)
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "7z", attributes: [.font: font]))
let b = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
let target = box.insetBy(dx: 2.2, dy: 3.2)
let k = min(target.width / b.width, target.height / b.height)
ctx.setBlendMode(.clear)
ctx.translateBy(x: target.midX, y: target.midY)
ctx.scaleBy(x: k, y: k)
ctx.translateBy(x: -b.midX, y: -b.midY)
for run in CTLineGetGlyphRuns(line) as! [CTRun] {
    let n = CTRunGetGlyphCount(run)
    var g = [CGGlyph](repeating: 0, count: n), p = [CGPoint](repeating: .zero, count: n)
    CTRunGetGlyphs(run, CFRange(location: 0, length: n), &g)
    CTRunGetPositions(run, CFRange(location: 0, length: n), &p)
    let f = (CTRunGetAttributes(run) as! [CFString: Any])[kCTFontAttributeName] as! CTFont
    for i in 0..<n {
        if let path = CTFontCreatePathForGlyph(f, g[i], nil) {
            var t = CGAffineTransform(translationX: p[i].x, y: p[i].y)
            if let m = path.copy(using: &t) { ctx.addPath(m) }
        }
    }
}
ctx.fillPath()
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
