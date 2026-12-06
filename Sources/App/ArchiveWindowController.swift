// SPDX-License-Identifier: GPL-3.0-or-later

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
        // The window's size is the user's (remembered), not the SwiftUI content's.
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 900, height: 560))
        window.minSize = NSSize(width: 560, height: 300)
        window.title = model.windowTitle(displayName: model.archiveName)
        window.toolbarStyle = .unified
        window.tabbingMode = .automatic
        super.init(window: window)
        model.window = window
        shouldCascadeWindows = false
        let toolbar = NSToolbar(identifier: "ArchiveToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar
        toolbar.isVisible = UserDefaults.standard.object(forKey: Self.toolbarShownKey) as? Bool ?? true
        toolbarObservation = toolbar.observe(\.isVisible, options: [.new]) { _, change in
            if let v = change.newValue { UserDefaults.standard.set(v, forKey: ArchiveWindowController.toolbarShownKey) }
        }
        window.delegate = self
        restoreFrame()
    }

    // MARK: Window size and position (remembered; new windows cascade from open ones)

    static let frameKey = "ArchiveWindowFrame"
    static let toolbarShownKey = "ArchiveToolbarShown"
    private var toolbarObservation: NSKeyValueObservation?
    private var frameRestored = false

    private func restoreFrame() {
        guard let window, let saved = UserDefaults.standard.string(forKey: Self.frameKey) else { return }
        let frame = NSRectFromString(saved)
        guard frame.width >= window.minSize.width, frame.height >= window.minSize.height else { return }
        window.setFrame(Self.onScreen(frame), display: false)
    }

    /// `frame` moved onto a connected screen (a display may have been unplugged).
    static func onScreen(_ frame: NSRect) -> NSRect {
        var frame = frame
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        return frame
    }

    /// Opening the archive again: show the window wherever it went.
    func bringToFront() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !window.styleMask.contains(.fullScreen) {
            let frame = Self.onScreen(window.frame)
            if frame != window.frame { window.setFrame(frame, display: false) }
        }
        showWindow(nil)
    }

    override func showWindow(_ sender: Any?) {
        if !frameRestored, let window {
            frameRestored = true
            // Don't open exactly on top of another archive window.
            let others = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.windowController is ArchiveWindowController }
            var frame = window.frame
            while others.contains(where: { abs($0.frame.minX - frame.minX) < 4 && abs($0.frame.maxY - frame.maxY) < 4 }) {
                frame.origin.x += 24
                frame.origin.y -= 24
            }
            if frame != window.frame { window.setFrame(frame, display: false) }
        }
        super.showWindow(sender)
    }

    private func saveFrame() {
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.frameKey)
    }

    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowWillClose(_ notification: Notification) {
        saveFrame()
        if let toolbar = window?.toolbar { UserDefaults.standard.set(toolbar.isVisible, forKey: Self.toolbarShownKey) }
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
        static let back = NSToolbarItem.Identifier("back")
        static let forward = NSToolbarItem.Identifier("forward")
        static let up = NSToolbarItem.Identifier("up")
        static let add = NSToolbarItem.Identifier("add")
        static let extract = NSToolbarItem.Identifier("extract")
        static let test = NSToolbarItem.Identifier("test")
        static let delete = NSToolbarItem.Identifier("delete")
        static let info = NSToolbarItem.Identifier("info")
        static let newFolder = NSToolbarItem.Identifier("newFolder")
        static let quickLook = NSToolbarItem.Identifier("quickLook")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.back, Item.forward, Item.up, .flexibleSpace, Item.add, Item.extract, Item.test, Item.delete, Item.info]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.back, Item.forward, Item.up, Item.add, Item.extract, Item.test, Item.delete, Item.info, Item.newFolder,
         Item.quickLook, .flexibleSpace, .space]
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
        case Item.back: setup(String(localized: "Back"), "chevron.left", #selector(goBack(_:)), "See folders you viewed previously (⌘[)")
        case Item.forward: setup(String(localized: "Forward"), "chevron.right", #selector(goForward(_:)), "See folders you viewed next (⌘])")
        case Item.up: setup(String(localized: "Up"), "arrow.up", #selector(goUp(_:)), "Go to the parent folder (⌘↑)")
        case Item.add: setup(String(localized: "Add"), "plus", #selector(addFiles(_:)), "Add files to this folder of the archive")
        case Item.extract: setup(String(localized: "Extract"), "arrow.down.doc", #selector(extract(_:)), "Extract files (⌘E)")
        case Item.test: setup(String(localized: "Test"), "checkmark.seal", #selector(test(_:)), "Test archive integrity (⌘T)")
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
        default: break
        }
        return validate(action)
    }

    private func validate(_ action: Selector) -> Bool {
        let loaded = model.listing != nil && !model.isBusy
        let sel = model.selectedNodes
        switch action {
        case #selector(goUp(_:)): return model.currentFolder?.parent != nil || model.isNested
        case #selector(goBack(_:)): return model.canGoBack && !model.isBusy
        case #selector(goForward(_:)): return model.canGoForward && !model.isBusy
        case #selector(addFiles(_:)), #selector(newFolder(_:)): return loaded && model.canAddFiles
        case #selector(delete(_:)): return loaded && model.canDelete && !sel.isEmpty
        case #selector(rename(_:)): return loaded && model.canModify && sel.count == 1
        case #selector(extract(_:)), #selector(extractAll(_:)), #selector(test(_:)), #selector(info(_:)): return loaded
        case #selector(openSelected(_:)): return loaded && !sel.isEmpty
        case #selector(openInside(_:)): return loaded && sel.count == 1 && !sel[0].isDirectory
        case #selector(openWith(_:)), #selector(openWithOther(_:)), #selector(quickLook(_:)):
            return loaded && sel.contains { !$0.isDirectory }
        case #selector(refresh(_:)): return !model.isBusy
        case #selector(calculateChecksum(_:)), #selector(writeChecksumFile(_:)): return loaded && !model.items.isEmpty
        case #selector(selectByMask(_:)), #selector(deselectByMask(_:)), #selector(invertSelection(_:)),
             #selector(deselectAll(_:)), #selector(selectByType(_:)), #selector(deselectByType(_:)),
             #selector(comment(_:)), #selector(toggleFlatView(_:)), #selector(sortBy(_:)):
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
    @objc func refresh(_ sender: Any?) { model.reload() }
    @objc func goBack(_ sender: Any?) { model.goBack() }
    @objc func goForward(_ sender: Any?) { model.goForward() }

    /// Open With › app (the app's URL is the item's representedObject).
    @objc func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        model.selectedNodes.filter { !$0.isDirectory }.forEach { model.openOutside($0, app: app) }
    }

    @objc func openWithOther(_ sender: Any?) {
        let files = model.selectedNodes.filter { !$0.isDirectory }
        guard !files.isEmpty else { return }
        OpenWithMenu.chooseApplication(window: window) { app in files.forEach { self.model.openOutside($0, app: app) } }
    }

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

    /// CRC SHA of the selected items (or the whole current folder when nothing is selected).
    /// CRC SHA › "SHA-256 -> name.sha256": checksum file of the selected items (or the current folder).
    @objc func writeChecksumFile(_ sender: Any?) {
        model.writeChecksumFile(extension: (sender as? NSMenuItem)?.representedObject as? String ?? "sha256")
    }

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
