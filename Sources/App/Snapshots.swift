// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import SwiftUI
import SevenZipKit

/// Debug-only: `SEVENZIPMANAGER_SNAPSHOTS=<folder>` (with the self-test) renders
/// the dialogs and Settings pages to PNG files, to check layouts per language.
@MainActor
enum Snapshots {
    static var folder: URL? {
        ProcessInfo.processInfo.environment["SEVENZIPMANAGER_SNAPSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func render<V: View>(_ view: V, name: String) async {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let renderer = ImageRenderer(content: view.environment(\.locale, Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")))
        renderer.scale = 1
        if let img = renderer.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            let lang = Bundle.main.preferredLocalizations.first ?? "en"
            try? rep.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("\(name)-render-\(lang).png"))
        }
        let hosting = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: hosting)
        w.styleMask = [.titled]
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        w.orderFront(nil)
        try? await Task.sleep(nanoseconds: 400_000_000)
        save(w.contentView, name: name)
        w.orderOut(nil)
    }

    static func save(_ view: NSView?, name: String) {
        guard let folder, let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let layer = view.layer, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            // SwiftUI text and controls live in layers that cacheDisplay skips.
            ctx.cgContext.clear(CGRect(origin: .zero, size: rep.size))
            ctx.cgContext.scaleBy(x: CGFloat(rep.pixelsWide) / view.bounds.width, y: CGFloat(rep.pixelsHigh) / view.bounds.height)
            if !view.isFlipped {
                ctx.cgContext.translateBy(x: 0, y: view.bounds.height)
                ctx.cgContext.scaleBy(x: 1, y: -1)
            }
            NSColor.windowBackgroundColor.setFill()
            layer.render(in: ctx.cgContext)
        }
        let lang = Bundle.main.preferredLocalizations.first ?? "en"
        try? rep.representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent("\(name)-\(lang).png"))
    }

    static func run(model: ArchiveViewModel, archive: URL) async {
        guard folder != nil else { return }
        await render(ExtractDialog(model: model, request: ExtractRequest(selection: Array(model.items.prefix(2)), baseFolder: "")),
                     name: "extract")
        await render(AddDialog(files: [archive], onCancel: {}, onOK: { _, _ in }), name: "add")
        await render(SupportPromptView {}, name: "support-prompt")
        let settings = SettingsWindow.make()
        settings.orderFront(nil)
        if let tabs = settings.contentViewController as? SettingsWindow {
            for tab in SettingsTab.allCases {
                tabs.select(tab, animate: false)
                try? await Task.sleep(nanoseconds: 500_000_000)
                save(settings.contentView?.superview, name: "settings-\(tab.rawValue)")
            }
        }
        settings.close()
    }
}
#endif
