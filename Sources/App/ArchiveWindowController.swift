import AppKit
import SwiftUI
import Quartz
import SevenZipKit

/// Window for one archive: SwiftUI content + AppKit toolbar and menu actions.
@MainActor
final class ArchiveWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation,
                                     NSWindowDelegate {
    let model: ArchiveViewModel

    init(model: ArchiveViewModel) {
        self.model = model
        let hosting = NSHostingController(rootView: ArchiveBrowserView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 900, height: 560))
        window.minSize = NSSize(width: 560, height: 300)
        window.title = model.windowTitle(displayName: model.archiveName)
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("ArchiveWindow")
        window.tabbingMode = .automatic
        super.init(window: window)
        model.window = window
        shouldCascadeWindows = true
        let toolbar = NSToolbar(identifier: "ArchiveToolbar")
        toolbar.delegate = self
        toolbar.displayMode = AppSettings.toolbarShowsText ? .iconAndLabel : .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar
        window.delegate = self
    }

    /// Closing while inside a modified nested archive: ask (per level) whether to
    /// write the changes back into the outer archives first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.hasPendingNestedChanges || !model.unsavedEditedFiles.isEmpty else { return true }
        Task {
            guard await model.confirmCloseWithEditedFiles() else { return }
            if await model.leaveNested(toDepth: 0, allowCancel: true) { sender.close() }
        }
        return false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        model.windowTitle(displayName: displayName)
    }

    // MARK: Toolbar

    private enum Item {
        static let up = NSToolbarItem.Identifier("up")
        static let add = NSToolbarItem.Identifier("add")
        static let extract = NSToolbarItem.Identifier("extract")
        static let test = NSToolbarItem.Identifier("test")
        static let delete = NSToolbarItem.Identifier("delete")
        static let info = NSToolbarItem.Identifier("info")
        static let newFolder = NSToolbarItem.Identifier("newFolder")
        static let quickLook = NSToolbarItem.Identifier("quickLook")
        static let copy = NSToolbarItem.Identifier("copy")
        static let move = NSToolbarItem.Identifier("move")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.up, .flexibleSpace, Item.add, Item.extract, Item.test, Item.copy, Item.move, Item.delete, Item.info]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.up, Item.add, Item.extract, Item.test, Item.copy, Item.move, Item.delete, Item.info, Item.newFolder, Item.quickLook,
         .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        item.target = self
        item.isBordered = true
        func setup(_ label: String, _ symbol: String, _ action: Selector, _ tip: String.LocalizationValue) {
            item.label = label
            item.paletteLabel = label
            item.toolTip = String(localized: tip)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.action = action
        }
        switch id {
        case Item.up: setup(String(localized: "Up"), "arrow.up", #selector(goUp(_:)), "Go to the parent folder (⌘↑)")
        case Item.add: setup(String(localized: "Add"), "plus", #selector(addFiles(_:)), "Add files to this folder of the archive")
        case Item.extract: setup(String(localized: "Extract"), "arrow.down.doc", #selector(extract(_:)), "Extract files (⌘E)")
        case Item.test: setup(String(localized: "Test"), "checkmark.seal", #selector(test(_:)), "Test archive integrity (⌘T)")
        case Item.copy: setup(String(localized: "Copy"), "doc.on.doc", #selector(copyTo(_:)), "Copy To… (⌥⌘C, F5)")
        case Item.move: setup(String(localized: "Move"), "arrow.right.doc.on.clipboard", #selector(moveTo(_:)), "Move To… (⌥⌘V, F6)")
        case Item.delete: setup(String(localized: "Delete"), "trash", #selector(delete(_:)), "Delete selected items (⌘⌫)")
        case Item.info: setup(String(localized: "Info"), "info.circle", #selector(info(_:)), "Archive and item properties (⌘I)")
        case Item.newFolder: setup(String(localized: "New Folder"), "folder.badge.plus", #selector(newFolder(_:)), "Create a folder in the archive")
        case Item.quickLook: setup(String(localized: "Quick Look"), "eye", #selector(quickLook(_:)), "Preview selected files (Space)")
        default: return nil
        }
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let action = item.action else { return true }
        return validate(action)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return true }
        switch action {
        case #selector(toggleFlatView(_:)): menuItem.state = model.flatView ? .on : .off
        case #selector(sortBy(_:)):
            menuItem.state = (menuItem.representedObject as? String) == model.sortKey.rawValue ? .on : .off
        case #selector(openHistory(_:)):
            guard let e = menuItem.representedObject as? ArchiveViewModel.HistoryEntry else { return false }
            return model.canOpen(e)
        default: break
        }
        return validate(action)
    }

    private func validate(_ action: Selector) -> Bool {
        let loaded = model.listing != nil && !model.isBusy
        let sel = model.selectedNodes
        switch action {
        case #selector(goUp(_:)): return model.currentFolder?.parent != nil || model.isNested
        case #selector(addFiles(_:)), #selector(newFolder(_:)): return loaded && model.canAddFiles
        case #selector(delete(_:)): return loaded && model.canModify && !sel.isEmpty
        case #selector(rename(_:)): return loaded && model.canModify && sel.count == 1
        case #selector(extract(_:)), #selector(extractAll(_:)), #selector(test(_:)), #selector(info(_:)): return loaded
        case #selector(openSelected(_:)): return loaded && !sel.isEmpty
        case #selector(openInside(_:)): return loaded && sel.count == 1
        case #selector(openOutside(_:)), #selector(quickLook(_:)): return loaded && sel.contains { !$0.isDirectory }
        case #selector(refresh(_:)): return !model.isBusy
        case #selector(calculateChecksum(_:)): return loaded && !model.items.isEmpty
        case #selector(copyTo(_:)): return loaded && !model.items.isEmpty
        case #selector(moveTo(_:)): return loaded && model.canModify && !model.items.isEmpty
        case #selector(view(_:)), #selector(edit(_:)): return loaded && sel.contains { !$0.isDirectory }
        case #selector(diff(_:)): return loaded && sel.filter { !$0.isDirectory }.count == 2
        case #selector(openInsideAny(_:)), #selector(openInsideParser(_:)): return loaded && sel.count == 1
        case #selector(createFile(_:)): return loaded && model.canAddFiles
        case #selector(selectByMask(_:)), #selector(deselectByMask(_:)), #selector(invertSelection(_:)),
             #selector(deselectAll(_:)), #selector(selectByType(_:)), #selector(deselectByType(_:)),
             #selector(comment(_:)), #selector(toggleFlatView(_:)), #selector(sortBy(_:)), #selector(addBookmark(_:)):
            return loaded
        case #selector(openRootFolder(_:)): return loaded && (model.isNested || model.currentFolder?.parent != nil)
        default: return true
        }
    }

    // MARK: Actions (also reached from the main menu via the responder chain)

    @objc func goUp(_ sender: Any?) { model.goUp() }
    @objc func addFiles(_ sender: Any?) { model.chooseFilesToAdd() }
    @objc func extract(_ sender: Any?) { model.showExtractDialog(selectionOnly: !model.selectedNodes.isEmpty) }
    @objc func extractAll(_ sender: Any?) { model.showExtractDialog(selectionOnly: false) }
    @objc func test(_ sender: Any?) { model.test() }
    @objc func delete(_ sender: Any?) { model.deleteSelection() }
    @objc func rename(_ sender: Any?) { model.renameSelection() }
    @objc func newFolder(_ sender: Any?) { model.createFolder() }
    @objc func info(_ sender: Any?) { model.showInfo = true }
    @objc func openSelected(_ sender: Any?) { model.openSelection() }
    @objc func openInside(_ sender: Any?) { model.selectedNodes.first.map { model.openInside($0) } }
    @objc func openOutside(_ sender: Any?) { model.selectedNodes.filter { !$0.isDirectory }.forEach { model.openOutside($0) } }
    @objc func refresh(_ sender: Any?) { model.reload() }

    // Windows 7-Zip commands (File, Edit, View, Favorites)
    @objc func copyTo(_ sender: Any?) { model.copyTo(move: false) }
    @objc func moveTo(_ sender: Any?) { model.copyTo(move: true) }
    @objc func view(_ sender: Any?) {
        if AppSettings.viewerProgram.isEmpty { quickLook(sender) } else { model.viewSelection() }
    }
    @objc func edit(_ sender: Any?) { model.editSelection() }
    @objc func diff(_ sender: Any?) { model.diffSelection() }
    @objc func openInsideAny(_ sender: Any?) { model.selectedNodes.first.map { model.openInside($0, type: "*") } }
    @objc func openInsideParser(_ sender: Any?) { model.selectedNodes.first.map { model.openInside($0, type: "#") } }
    @objc func createFile(_ sender: Any?) { model.createFile() }
    @objc func comment(_ sender: Any?) { model.showComment() }
    @objc func selectByMask(_ sender: Any?) { model.selectByMask(add: true) }
    @objc func deselectByMask(_ sender: Any?) { model.selectByMask(add: false) }
    @objc func selectByType(_ sender: Any?) { model.selectByType(add: true) }
    @objc func deselectByType(_ sender: Any?) { model.selectByType(add: false) }
    @objc func invertSelection(_ sender: Any?) { model.invertSelection() }
    @objc func deselectAll(_ sender: Any?) { model.selection = [] }
    @objc func toggleFlatView(_ sender: Any?) { model.flatView.toggle() }
    @objc func openRootFolder(_ sender: Any?) { model.openRootFolder() }
    @objc func sortBy(_ sender: NSMenuItem) {
        guard let key = (sender.representedObject as? String).flatMap(SortKey.init(rawValue:)) else { return }
        if model.sortKey == key { model.sortAscending.toggle() } else { model.sortKey = key; model.sortAscending = true }
    }
    @objc func openHistory(_ sender: NSMenuItem) {
        (sender.representedObject as? ArchiveViewModel.HistoryEntry).map(model.open(history:))
    }
    @objc func addBookmark(_ sender: NSMenuItem) { model.bookmark(slot: sender.tag) }

    /// CRC SHA of the selected items (or the whole current folder when nothing is selected).
    @objc func calculateChecksum(_ sender: Any?) {
        let method = (sender as? NSMenuItem)?.representedObject as? String ?? "CRC32"
        model.calculateChecksum(method: method)
    }

    @objc func quickLook(_ sender: Any?) {
        if let table = findTable(in: window?.contentView) {
            window?.makeFirstResponder(table)
            table.toggleQuickLook()
        }
    }

    private func findTable(in view: NSView?) -> ArchiveNSTableView? {
        guard let view else { return nil }
        if let t = view as? ArchiveNSTableView { return t }
        for sub in view.subviews { if let t = findTable(in: sub) { return t } }
        return nil
    }
}
