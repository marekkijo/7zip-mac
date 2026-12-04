// SPDX-License-Identifier: GPL-3.0-or-later
// Renders the icon showcase images used in README.md (transparent, readable on light and dark).
// Usage:
//   swift Tools/make_doc_icons.swift --preview build/readme-icons/doc
//   for v in graphite dark light blue green orange purple classic glass; do
//     swift Tools/make_icon.swift $v build/readme-icons/app/$v.png 512; done
//   swift Tools/make_readme_icons.swift build/readme-icons docs/images
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: make_readme_icons.swift <icons dir> <out dir>\n".utf8))
    exit(1)
}
let src = args[1], outDir = args[2]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let labelColor = NSColor(calibratedRed: 0.53, green: 0.56, blue: 0.60, alpha: 1)

func canvas(_ w: CGFloat, _ h: CGFloat, _ draw: (_ fy: (NSRect) -> NSRect) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(h), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx
    draw { r in NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func image(_ path: String) -> NSImage {
    guard let img = NSImage(contentsOfFile: path) else { fatalError("missing \(path)") }
    return img
}

func label(_ text: String, _ r: NSRect, size: CGFloat, weight: NSFont.Weight = .semibold, align: NSTextAlignment = .center) {
    let para = NSMutableParagraphStyle(); para.alignment = align
    (text as NSString).draw(in: r, withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: labelColor, .paragraphStyle: para,
    ])
}

/// Crops transparent borders, keeping `pad` pixels around the content.
func trimmed(_ rep: NSBitmapImageRep, pad: Int = 24) -> NSBitmapImageRep {
    var minX = rep.pixelsWide, minY = rep.pixelsHigh, maxX = -1, maxY = -1
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
    }
    guard maxX >= 0, let cg = rep.cgImage else { return rep }
    let r = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                   width: min(rep.pixelsWide, maxX + pad + 1) - max(0, minX - pad),
                   height: min(rep.pixelsHigh, maxY + pad + 1) - max(0, minY - pad))
    return NSBitmapImageRep(cgImage: cg.cropping(to: r)!)
}

func save(_ rep: NSBitmapImageRep, _ name: String) {
    let path = "\(outDir)/\(name)"
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
}

// 1. Document icon sets (build setting DOC_ICON_SET) × format families.
let formats = [("7z", "7z"), ("zip", "zip"), ("rar", "rar"), ("tar_gz", "tar.gz"), ("dmg", "dmg"),
               ("cab", "cab"), ("001", "001"), ("sha256", "sha256")]
let sets = [("graphite", "Graphite"), ("dark", "Dark"), ("light", "Light"), ("classic", "Classic"), ("accent", "Accent"),
            ("accent-light", "Accent Light"), ("accent-dark", "Accent Dark"), ("accent-silver", "Accent Silver"),
            ("accent-midnight", "Accent Midnight")]
do {
    let icon: CGFloat = 200, gap: CGFloat = 12, margin: CGFloat = 16, labelW: CGFloat = 250, headH: CGFloat = 44
    let w = margin * 2 + labelW + CGFloat(formats.count) * icon + CGFloat(formats.count - 1) * gap
    let h = margin * 2 + headH + CGFloat(sets.count) * icon + CGFloat(sets.count - 1) * gap
    save(canvas(w, h) { fy in
        for (c, (_, name)) in formats.enumerated() {
            let x = margin + labelW + CGFloat(c) * (icon + gap)
            label(".\(name)", fy(NSRect(x: x, y: margin, width: icon, height: 36)), size: 26)
        }
        for (r, (set, name)) in sets.enumerated() {
            let y = margin + headH + CGFloat(r) * (icon + gap)
            label(name, fy(NSRect(x: margin, y: y + icon / 2 - 18, width: labelW - 16, height: 40)), size: 28, align: .right)
            for (c, (fmt, _)) in formats.enumerated() {
                let x = margin + labelW + CGFloat(c) * (icon + gap)
                image("\(src)/doc/\(set)/\(fmt)-512.png").draw(in: fy(NSRect(x: x, y: y, width: icon, height: icon)))
            }
        }
    }, "document-icon-sets.png")
}

// 2. Fans: icons spread like a hand of cards, the middle one on top.
func fan(_ files: [String], icon: CGFloat, radius: CGFloat, step: CGFloat, name: String) {
    let n = files.count
    let half = CGFloat(n - 1) / 2
    let maxA = half * step * .pi / 180
    let margin: CGFloat = 60
    let w = 2 * radius * sin(maxA) + icon * 1.4 + margin * 2
    let h = icon * 1.25 + radius * (1 - cos(maxA)) + icon * 0.35 + margin * 2
    let pivot = CGPoint(x: w / 2, y: margin + icon * 0.6 - radius)   // AppKit coordinates: y grows up
    let top = h - margin - icon * 0.6
    let order = (0..<n).sorted { abs(CGFloat($0) - half) > abs(CGFloat($1) - half) }
    save(canvas(w, h) { _ in
        let ctx = NSGraphicsContext.current!.cgContext
        for i in order {
            let a = (CGFloat(i) - half) * step * .pi / 180
            let dist = abs(CGFloat(i) - half) / max(half, 1)
            let size = icon * (1 - 0.18 * dist)
            let c = CGPoint(x: pivot.x + radius * sin(a), y: top - radius * (1 - cos(a)) + (pivot.y - pivot.y))
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: -a)
            ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.04), blur: size * 0.12,
                          color: NSColor(calibratedWhite: 0, alpha: 0.45).cgColor)
            image(files[i]).draw(in: NSRect(x: -size / 2, y: -size / 2, width: size, height: size))
            ctx.restoreGState()
        }
    }.trimmedFan, name)
}

extension NSBitmapImageRep { var trimmedFan: NSBitmapImageRep { trimmed(self) } }

let appOrder = ["classic", "orange", "green", "light", "graphite", "dark", "blue", "purple", "glass"]
fan(appOrder.map { "\(src)/app/\($0).png" }, icon: 380, radius: 2000, step: 8, name: "app-icons.png")
let docOrder = ["001", "dmg", "zip", "7z", "rar", "tar_gz", "cab", "sha256"]
fan(docOrder.map { "\(src)/doc/graphite/\($0)-512.png" }, icon: 360, radius: 1900, step: 8, name: "document-icons.png")
