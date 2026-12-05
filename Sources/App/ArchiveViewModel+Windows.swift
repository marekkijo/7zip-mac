// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import UniformTypeIdentifiers
import SevenZipKit

/// Selection, comment and navigation commands.
extension ArchiveViewModel {
    // MARK: Selection (Edit menu)

    func select(where predicate: (ArchiveNode) -> Bool, add: Bool) {
        let matching = Set(items.filter(predicate).map(\.path))
        selection = add ? selection.union(matching) : selection.subtracting(matching)
    }

    func invertSelection() {
        selection = Set(items.map(\.path)).subtracting(selection)
    }

    /// Select… / Deselect…: by a wildcard mask such as "*.txt".
    func selectByMask(add: Bool) {
        Task {
            guard let mask = await Prompts.text(add ? String(localized: "Select") : String(localized: "Deselect"),
                                                initial: "*", ok: String(localized: "OK"), window: window) else { return }
            select(where: { fnmatch(mask.lowercased(), $0.name.lowercased(), 0) == 0 }, add: add)
        }
    }

    /// Select by Type / Deselect by Type: items with the extension of the focused item.
    func selectByType(add: Bool) {
        let focused = focusedPath.flatMap { p in selection.contains(p) ? items.first { $0.path == p } : nil }
        guard let ref = focused ?? selectedNodes.last ?? items.first else { return }
        let ext = (ref.name as NSString).pathExtension.lowercased()
        select(where: { $0.isDirectory == ref.isDirectory && ($0.name as NSString).pathExtension.lowercased() == ext }, add: add)
    }

    // MARK: Comment

    /// Comment…: shows the selected item's comment, or the archive's. Zip archive
    /// comments can be edited (written with macOS's zip, as 7zz can't).
    func showComment() {
        let item = selectedNodes.count == 1 ? selectedNodes[0] : nil
        if let itemComment = item?.entry?.comment {
            Task { _ = await Self.commentSheet(itemComment, editable: false, window: window) }
            return
        }
        let text = listing?.property("Comment") ?? ""
        let editable = canEditComment
        Task {
            guard let newText = await Self.commentSheet(text, editable: editable, window: window),
                  editable, newText != text else { return }
            do {
                try await ZipComment.write(newText, to: archiveURL)
                await markModified()
                await load()
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot save the comment"), window: window)
            }
        }
    }

    /// Only zip archives have an archive comment that can be written.
    var canEditComment: Bool {
        canModify && listing?.type?.lowercased() == "zip" && ZipComment.isAvailable
    }

    /// The comment in a text view; returns the text when confirmed.
    private static func commentSheet(_ text: String, editable: Bool, window: NSWindow?) async -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Comment")
        if !editable && text.isEmpty {
            alert.informativeText = String(localized: "There is no comment.")
            _ = await Prompts.present(alert, window: window)
            return nil
        }
        alert.addButton(withTitle: editable ? String(localized: "Save") : String(localized: "OK"))
        if editable { alert.addButton(withTitle: String(localized: "Cancel")) }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(frame: scroll.bounds)
        view.autoresizingMask = [.width]
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.font = .systemFont(ofSize: NSFont.systemFontSize)
        view.string = text
        view.isEditable = editable
        scroll.documentView = view
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = view
        guard await Prompts.present(alert, window: window) == .alertFirstButtonReturn else { return nil }
        return view.string
    }

    // MARK: Navigation

    func openRootFolder() {
        Task {
            guard await leaveNested(toDepth: 0) else { return }
            navigate(toPath: "")
        }
    }
}

/// File › Open With and the list's "Open With" submenu: the apps that can open
/// the file type (default first), then "Other…". Files are extracted to a temp
/// folder like a double-click, and edits are offered back to the archive.
@MainActor
enum OpenWithMenu {
    static func make(for files: [ArchiveNode]) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Open With"))
        populate(menu, for: files)
        return menu
    }

    static func populate(_ menu: NSMenu, for files: [ArchiveNode]) {
        menu.removeAllItems()
        let files = files.filter { !$0.isDirectory }
        guard let first = files.first else {
            menu.addItem(withTitle: String(localized: "No Files Selected"), action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        let ext = (first.name as NSString).pathExtension
        let type = UTType(filenameExtension: ext) ?? .data
        let me = Bundle.main.bundleURL.standardizedFileURL
        let def = NSWorkspace.shared.urlForApplication(toOpen: type).map(\.standardizedFileURL).flatMap { $0 == me ? nil : $0 }
        var seen = Set<String>()
        var others: [URL] = []
        for app in NSWorkspace.shared.urlsForApplications(toOpen: type).map(\.standardizedFileURL) where app != me && app != def {
            let id = Bundle(url: app)?.bundleIdentifier ?? app.path
            if seen.insert(id).inserted { others.append(app) }
        }
        others.sort { name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending }
        if let def {
            menu.addItem(item(def, title: String(localized: "\(name(of: def)) (default)")))
            if !others.isEmpty { menu.addItem(.separator()) }
        }
        others.forEach { menu.addItem(item($0, title: name(of: $0))) }
        if def == nil && others.isEmpty {
            menu.addItem(withTitle: String(localized: "No Applications"), action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Other…"), action: #selector(ArchiveWindowController.openWithOther(_:)), keyEquivalent: "")
    }

    private static func name(of app: URL) -> String {
        (FileManager.default.displayName(atPath: app.path) as NSString).deletingPathExtension
    }

    private static func item(_ app: URL, title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(ArchiveWindowController.openWith(_:)), keyEquivalent: "")
        i.representedObject = app
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 16, height: 16)
        i.image = icon
        return i
    }

    /// "Other…": choose any application.
    static func chooseApplication(window: NSWindow?, _ done: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "Open")
        panel.message = String(localized: "Choose an application to open the document.")
        let handler: (NSApplication.ModalResponse) -> Void = { r in
            if r == .OK, let url = panel.url { done(url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }
}
