#if DEBUG
import AppKit
import SevenZipKit

/// Debug-only smoke test: `SEVENZIPMANAGER_SELFTEST=/path/archive.7z` opens the
/// archive through NSDocumentController, drives the view model and prints results.
@MainActor
enum SelfTest {
    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["SEVENZIPMANAGER_SELFTEST"] else { return }
        Task { @MainActor in
            func out(_ s: String) { FileHandle.standardError.write(Data(("SELFTEST " + s + "\n").utf8)) }
            let url = URL(fileURLWithPath: path)
            let doc: NSDocument? = await withCheckedContinuation { c in
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { d, _, e in
                    if let e { out("open error \(e)") }
                    c.resume(returning: d)
                }
            }
            guard let model = (doc as? ArchiveDocument)?.model else { out("FAIL no model"); exit(1) }
            for _ in 0..<50 where model.listing == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard let listing = model.listing else { out("FAIL no listing: \(model.loadError ?? "-")"); exit(1) }
            out("type=\(listing.type ?? "?") entries=\(listing.entries.count) root=\(model.items.map(\.name))")
            let fileMenu = NSApp.mainMenu?.items.first { $0.title == "File" }?.submenu
            out("file menu=\(fileMenu?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? [])")
            out("icon styles=\(AppIconStyle.allCases.map { "\($0.rawValue):\($0.image != nil)" }) dockIcon=\(NSApp.applicationIconImage != nil)")
            out("window=\(model.window?.title ?? "nil") canModify=\(model.canModify)")
            if let folder = model.items.first(where: { $0.isDirectory }) {
                model.open(folder)
                out("in \(model.currentPath): \(model.items.map(\.name))")
                if let file = model.items.first(where: { !$0.isDirectory }) {
                    if let (_, urls) = await model.extractToTemp([file]), let u = urls.first {
                        out("temp extract \(file.name) exists=\(FileManager.default.fileExists(atPath: u.path))")
                    }
                    let dest = FileManager.default.temporaryDirectory.appendingPathComponent("7zm-selftest-\(UUID().uuidString)")
                    try? await model.extractForDrag(file, into: dest)
                    out("drag extract exists=\(FileManager.default.fileExists(atPath: dest.appendingPathComponent(file.name).path))")
                }
                model.goUp()
                out("after up: \(model.currentPath.isEmpty ? "<root>" : model.currentPath) selection=\(model.selection)")
            }
            model.sortKey = .size
            model.sortAscending = false
            out("sorted by size desc: \(model.items.map(\.name))")
            out("info sections=\(model.infoRows().count)")
            out("OK")
            NSApp.terminate(nil)
        }
    }
}
#endif
