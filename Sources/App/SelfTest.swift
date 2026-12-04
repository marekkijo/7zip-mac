// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import SevenZipKit

/// Debug-only smoke test: `SEVENZIPMANAGER_SELFTEST=/path/archive.7z` opens the
/// archive through NSDocumentController, drives the view model and prints results.
@MainActor
enum SelfTest {
    /// View state the test changes; put back afterwards so the user's choices survive.
    private static let viewKeys = ["ListSortKey", "ListSortAscending", "ListFlatView", ArchiveWindowController.frameKey,
                                   ArchiveTableView.Coordinator.columnsKey, ArchiveWindowController.toolbarShownKey,
                                   SettingsWindow.tabKey, "NSWindow Frame Settings"]
    private static var savedDefaults: [String: Any] = [:]

    private static func saveDefaults() {
        for k in viewKeys { savedDefaults[k] = UserDefaults.standard.object(forKey: k) }
    }

    private static func restoreDefaults() {
        for k in viewKeys { UserDefaults.standard.set(savedDefaults[k], forKey: k) }
    }

    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["SEVENZIPMANAGER_SELFTEST"] else { return }
        saveDefaults()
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
            // Nested archive: enter in the same window, modify, leave with write-back.
            if let nestedNode = model.items.first(where: { ArchiveViewModel.archiveExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }) {
                ArchiveViewModel.debugAutoWriteBack = true
                await model.enterNested(nestedNode)
                out("nested: crumbs=\(model.crumbs.map(\.title)) title=\(model.window?.title ?? "-") items=\(model.items.map(\.name)) canModify=\(model.canModify)")
                let extra = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-added-\(UUID().uuidString.prefix(4)).txt")
                try? "added".write(to: extra, atomically: true, encoding: .utf8)
                model.addFiles([extra], confirm: false)
                for _ in 0..<100 where !model.hasUnsavedNestedChanges { try? await Task.sleep(nanoseconds: 50_000_000) }
                for _ in 0..<100 where model.isBusy { try? await Task.sleep(nanoseconds: 50_000_000) }
                out("nested modified=\(model.hasUnsavedNestedChanges) items=\(model.items.map(\.name))")
                model.goUp()
                for _ in 0..<100 where model.isNested || model.isBusy { try? await Task.sleep(nanoseconds: 50_000_000) }
                out("left nested: isNested=\(model.isNested) title=\(model.window?.title ?? "-") selection=\(model.selection)")
                await model.enterNested(nestedNode)
                out("re-entered: items=\(model.items.map(\.name))")
                await model.leaveNested()
            }
            // Menus (Finder layout)
            for title in ["Edit", "View", "Go", "Tools"] {
                let m = NSApp.mainMenu?.items.first { $0.title == title }?.submenu
                m?.delegate?.menuNeedsUpdate?(m!)
                out("\(title) menu=\(m?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? [])")
            }
            model.flatView = true
            out("flat view: \(model.items.map(model.displayName))")
            model.flatView = false
            // Back / Forward across folders and nested archives.
            out("back list: \(model.backList.map { ($0.chain + [$0.path]).joined(separator: " › ") })")
            let before = (model.nestedChain, model.currentPath)
            model.goBack()
            for _ in 0..<100 where model.isBusy || model.canGoForward == false { try? await Task.sleep(nanoseconds: 50_000_000) }
            out("after back: chain=\(model.nestedChain) path=\(model.currentPath) canForward=\(model.canGoForward)")
            model.goForward()
            for _ in 0..<100 where model.isBusy || (model.nestedChain, model.currentPath) != before { try? await Task.sleep(nanoseconds: 50_000_000) }
            out("after forward: chain=\(model.nestedChain) path=\(model.currentPath) same=\((model.nestedChain, model.currentPath) == before)")
            // Open With for a text file.
            if let txt = model.listing?.node(at: "docs/a.txt") {
                let m = OpenWithMenu.make(for: [txt])
                out("open with a.txt: \(m.items.prefix(3).map { $0.isSeparatorItem ? "-" : $0.title }) … last=\(m.items.last?.title ?? "-")")
            }
            // Settings window: Language popup label and page heights.
            let settings = SettingsWindow.make()
            if let tabs = settings.contentViewController as? SettingsWindow {
                var heights: [String] = []
                for page in tabs.pages {
                    tabs.select(page.tab, animate: false)
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    let label = page.tab.title
                    heights.append("\(label)=\(Int(settings.contentRect(forFrameRect: settings.frame).height))")
                    if let sv = page.view as? NSScrollView, let doc = sv.documentView, doc.frame.height > sv.frame.height {
                        heights.append("(\(label) scrolls: doc=\(Int(doc.frame.height)) flipped=\(doc.isFlipped) visibleTop=\(Int(sv.documentVisibleRect.minY)))")
                    }
                }
                out("language picker=\(AppLanguage.pickerValue) override=\(AppLanguage.override ?? "nil") available=\(AppLanguage.available.prefix(3))")
                out("settings heights: \(heights)")
            }
            settings.close()
            model.select(where: { $0.name.hasSuffix(".zip") }, add: true)
            out("select *.zip: \(model.selection.sorted())")
            model.invertSelection()
            out("inverted: \(model.selection.sorted())")
            let q = Data("0083;6750a000;Safari;".utf8)
            _ = q.withUnsafeBytes { setxattr(url.path, Quarantine.attribute, $0.baseAddress, q.count, 0, 0) }
            if let file = model.listing?.node(at: "docs/a.txt") {
                if let (_, urls) = await model.extractToTemp([file]), let u = urls.first {
                    out("quarantine on temp copy=\(getxattr(u.path, Quarantine.attribute, nil, 0, 0, 0) > 0)")
                }
            }
            if let engine = try? SevenZipEngine.located() {
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-hash.txt")
                try? "hello".write(to: f, atomically: true, encoding: .utf8)
                if let r = try? await engine.hash(files: [f, f], method: "*") {
                    out("checksum rows=\(r.summaryRows.map(\.label).prefix(4)) files=\(r.fileCount) size=\(ByteText.describe(r.totalSize))")
                }
                let sum = f.deletingLastPathComponent().appendingPathComponent("selftest-hash.txt.sha256")
                try? FileManager.default.removeItem(at: sum)
                _ = try? await engine.writeChecksumFile(files: [f], to: sum)
                let t = try? await engine.test(archive: sum)
                out("sha256 file=\((try? String(contentsOf: sum, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "-") test ok=\(t?.output.contains("Everything is Ok") == true)")
                out("split size 10M=\(SplitFiles.parseSize("10M") ?? 0)")
            }
            out("quick name: \(QuickActions.quickArchiveURL(for: [url], format: .sevenZip).lastPathComponent)")
            // Retest fixes: names, Open as archive URL, menus, remembered view state.
            let notes = FileManager.default.temporaryDirectory.appendingPathComponent("notes.txt")
            try? "x".write(to: notes, atomically: true, encoding: .utf8)
            out("gzip name=\(AddDialog.defaultArchiveName(for: [notes], format: .gzip)) 7z name=\(AddDialog.defaultArchiveName(for: [notes], format: .sevenZip))")
            out("rename 7z->gz proposed=\(AddDialog.renamed("/t/notes.7z", from: .sevenZip, to: .gzip, proposed: "/t/notes.7z", newProposed: "/t/notes.txt.gz")) typed=\(AddDialog.renamed("/t/backup.tar.gz", from: .gzip, to: .xz, proposed: "/t/x.gz", newProposed: "/t/x.xz"))")
            if let u = FinderMenuSettings.makeURL(action: .openAs, paths: [url], token: "t", type: "#"), let p = FinderMenuSettings.parse(u) {
                out("openAs url action=\(p.action) type=\(p.type ?? "-") hiddenByDefault=\(FinderMenuSettings.defaultHidden.contains(.openAs))")
            }
            let appMenu = NSApp.mainMenu?.items.first?.submenu
            out("app menu=\(appMenu?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? [])")
            let crc = fileMenu?.items.first { $0.title == "CRC SHA" }?.submenu
            out("crc sha menu tail=\(crc?.items.suffix(4).map(\.title) ?? [])")
            out("checksum hidden defaults: sha1=\(FinderMenuSettings.defaultHidden.contains(.checksumFileSHA1)) sha256=\(FinderMenuSettings.defaultHidden.contains(.checksumFile))")
            model.flatView = true
            out("flat view stored=\(UserDefaults.standard.bool(forKey: "ListFlatView")) sort stored=\(UserDefaults.standard.string(forKey: "ListSortKey") ?? "-")")
            model.flatView = false
            // Checksum file from the archive window, then its verification report rows.
            if let docs = model.listing?.node(at: "docs/a.txt") {
                let md5 = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-a.txt.md5")
                let ok = await model.writeChecksumFile([docs], folder: "docs", to: md5)
                let line = (try? String(contentsOf: md5, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "-"
                out("archive md5 file ok=\(ok) line=\(line)")
                let entries = ChecksumVerify.entries(of: md5)
                out("md5 entries=\(entries.map(\.name))")
            }
            if let engine = try? SevenZipEngine.located() {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-verify-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for n in ["good.txt", "bad.txt", "gone.txt"] { try? n.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }
                let sum = dir.appendingPathComponent("files.sha256")
                _ = try? await engine.writeChecksumFile(files: ["good.txt", "bad.txt", "gone.txt"].map { dir.appendingPathComponent($0) }, to: sum)
                try? "changed".write(to: dir.appendingPathComponent("bad.txt"), atomically: true, encoding: .utf8)
                try? FileManager.default.removeItem(at: dir.appendingPathComponent("gone.txt"))
                if let r = try? await engine.testReport(archive: sum) {
                    let rows = ChecksumVerify.classify(ChecksumVerify.entries(of: sum), result: r)
                    out("verify rows=\(rows.map { "\($0.name):\($0.status.title)" })")
                }
            }
            // Open as archive: a file without extension, and a file that is no archive.
            let noExt = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-noext-\(UUID().uuidString.prefix(4))")
            try? FileManager.default.copyItem(at: url, to: noExt)
            let plain = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-plain-\(UUID().uuidString.prefix(4))")
            try? "not an archive".write(to: plain, atomically: true, encoding: .utf8)
            for (f, t) in [(noExt, "*"), (plain, "*")] {
                SevenZipEngine.setOpenType(t, for: f)
                let d: NSDocument? = await withCheckedContinuation { c in
                    NSDocumentController.shared.openDocument(withContentsOf: f, display: true) { d, _, e in
                        if let e { out("open \(f.lastPathComponent) error=\(e.localizedDescription)") }
                        c.resume(returning: d)
                    }
                }
                if let m = (d as? ArchiveDocument)?.model {
                    for _ in 0..<50 where m.listing == nil && m.loadError == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    out("open as archive \(f.lastPathComponent.prefix(15)): entries=\(m.listing?.entries.count ?? -1) error=\(m.loadError ?? "-")")
                }
                d?.close()
            }
            // Checksum files never open in an archive window (any open path).
            out("doc controller=\(type(of: NSDocumentController.shared)) readable=\(SevenZipError.readable("ERROR: E_NOTIMPL"))")
            let sumFile = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-route.sha256")
            try? "0000000000000000000000000000000000000000000000000000000000000000  x.txt\n".write(to: sumFile, atomically: true, encoding: .utf8)
            let routed: NSDocument? = await withCheckedContinuation { c in
                NSDocumentController.shared.openDocument(withContentsOf: sumFile, display: true) { d, _, _ in c.resume(returning: d) }
            }
            out("checksum via document controller: document=\(routed == nil ? "none (report)" : "OPENED")")
            out("welcome after opening files: \(AppDelegate.shared?.shouldShowWelcomeAtLaunch == false ? "no" : "SHOWN")")
            // RAR: the Lite variant uses a tool the user installed (skipped without one).
            let rarStatus = RarSupport.status()
            out("rar status=\(rarStatus)")
            let rar = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-\(UUID().uuidString.prefix(4)).rar")
            try? RarFixture.make([("docs", nil), ("docs/readme.txt", "hello rar\n"), ("top.txt", "top\n")]).write(to: rar)
            defer { try? FileManager.default.removeItem(at: rar) }
            if rarStatus != .missing {
                let d: NSDocument? = await withCheckedContinuation { c in
                    NSDocumentController.shared.openDocument(withContentsOf: rar, display: true) { d, _, e in
                        if let e { out("open rar error=\(e.localizedDescription)") }
                        c.resume(returning: d)
                    }
                }
                if let m = (d as? ArchiveDocument)?.model {
                    for _ in 0..<50 where m.listing == nil && m.loadError == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    out("rar: type=\(m.listing?.type ?? "-") items=\(m.items.map(\.name)) error=\(m.loadError ?? "-")")
                    if let node = m.listing?.node(at: "docs/readme.txt"), let (_, urls) = await m.extractToTemp([node]), let u = urls.first {
                        out("rar temp extract=\((try? String(contentsOf: u, encoding: .utf8)) == "hello rar\n" ? "ok" : "WRONG")")
                    }
                    if let engine = try? SevenZipEngine.located(), let r = try? await engine.testReport(archive: rar) {
                        out("rar test ok=\(r.isOK) files=\(r.files ?? -1)")
                    }
                }
                d?.close()
            } else {
                out("rar: skipped (no RAR tool; needsTool=\(RarHelp.needsTool(for: rar)) for7z=\(RarHelp.needsTool(for: url)))")
            }
            await Snapshots.run(model: model, archive: url)
            restoreDefaults()
            out("OK")
            NSApp.terminate(nil)
        }
    }
}
#endif
