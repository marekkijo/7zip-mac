// SPDX-License-Identifier: GPL-3.0-or-later
// Renders the icon showcase images used in README.md (transparent, readable on light and dark).
// Usage:
//   swift Tools/make_doc_icons.swift --preview build/readme-icons/doc
//   mkdir -p build/readme-icons/app; for v in graphite dark light blue green orange purple classic glass; do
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

/// Draws an image without smoothing (small icons scaled up keep their pixels).
func drawPixelated(_ img: NSImage, in r: NSRect) {
    let ctx = NSGraphicsContext.current!
    let old = ctx.imageInterpolation
    ctx.imageInterpolation = .none
    img.draw(in: r)
    ctx.imageInterpolation = old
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
    // Each cell: the large icon, and under it the 32 and 16 px drawings at 2x (pixels kept).
    let icon: CGFloat = 200, small: CGFloat = 64, smallGap: CGFloat = 10, gap: CGFloat = 20, margin: CGFloat = 16
    let labelW: CGFloat = 250, headH: CGFloat = 44, rowH = icon + smallGap + small
    let w = margin * 2 + labelW + CGFloat(formats.count) * icon + CGFloat(formats.count - 1) * gap
    let h = margin * 2 + headH + CGFloat(sets.count) * rowH + CGFloat(sets.count - 1) * gap
    save(canvas(w, h) { fy in
        for (c, (_, name)) in formats.enumerated() {
            let x = margin + labelW + CGFloat(c) * (icon + gap)
            label(".\(name)", fy(NSRect(x: x, y: margin, width: icon, height: 36)), size: 26)
        }
        for (r, (set, name)) in sets.enumerated() {
            let y = margin + headH + CGFloat(r) * (rowH + gap)
            label(name, fy(NSRect(x: margin, y: y + icon / 2 - 18, width: labelW - 16, height: 40)), size: 28, align: .right)
            for (c, (fmt, _)) in formats.enumerated() {
                let x = margin + labelW + CGFloat(c) * (icon + gap)
                image("\(src)/doc/\(set)/\(fmt)-512.png").draw(in: fy(NSRect(x: x, y: y, width: icon, height: icon)))
                let sx = x + (icon - small * 1.5 - 16) / 2, sy = y + icon + smallGap
                drawPixelated(image("\(src)/doc/\(set)/\(fmt)-32.png"), in: fy(NSRect(x: sx, y: sy, width: small, height: small)))
                drawPixelated(image("\(src)/doc/\(set)/\(fmt)-16.png"),
                              in: fy(NSRect(x: sx + small + 16, y: sy + small / 2, width: small / 2, height: small / 2)))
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

// 3. Small icons as Finder's list view shows them (32 px at 16 pt), on light and dark. Shown at half size.
do {
    let names = [("7z", "Holiday photos.7z"), ("zip", "Invoices 2026.zip"), ("rar", "Old projects.rar"),
                 ("tar_gz", "backup.tar.gz"), ("dmg", "Installer.dmg"), ("cab", "drivers.cab"),
                 ("001", "Video.7z.001"), ("sha256", "checksums.sha256")]
    let rowH: CGFloat = 44, panelW: CGFloat = 520, pad: CGFloat = 12, gap: CGFloat = 24
    let panelH = rowH * CGFloat(names.count) + pad * 2
    let w = panelW * 2 + gap, h = panelH
    let panels: [(bg: NSColor, stripe: NSColor, text: NSColor)] = [
        (NSColor(calibratedWhite: 1, alpha: 1), NSColor(calibratedWhite: 0.955, alpha: 1), NSColor(calibratedWhite: 0.11, alpha: 1)),
        (NSColor(calibratedWhite: 0.12, alpha: 1), NSColor(calibratedWhite: 0.16, alpha: 1), NSColor(calibratedWhite: 0.9, alpha: 1)),
    ]
    save(canvas(w, h) { fy in
        for (p, colors) in panels.enumerated() {
            let px = CGFloat(p) * (panelW + gap)
            let panel = NSBezierPath(roundedRect: fy(NSRect(x: px, y: 0, width: panelW, height: panelH)), xRadius: 20, yRadius: 20)
            colors.bg.setFill(); panel.fill()
            NSColor(calibratedWhite: 0.5, alpha: 0.35).setStroke(); panel.lineWidth = 2; panel.stroke()
            NSGraphicsContext.saveGraphicsState()
            panel.addClip()
            for (i, (fmt, name)) in names.enumerated() {
                let y = pad + CGFloat(i) * rowH
                if i % 2 == 1 { colors.stripe.setFill(); fy(NSRect(x: px, y: y, width: panelW, height: rowH)).fill() }
                image("\(src)/doc/graphite/\(fmt)-32.png").draw(in: fy(NSRect(x: px + 24, y: y + 6, width: 32, height: 32)))
                (name as NSString).draw(in: fy(NSRect(x: px + 70, y: y + 7, width: panelW - 90, height: 32)), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 26), .foregroundColor: colors.text,
                ])
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }, "document-icons-list.png")
}
