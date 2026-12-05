// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Quartz
import UniformTypeIdentifiers
import SevenZipKit

/// NSTableView listing the current archive folder.
struct ArchiveTableView: NSViewRepresentable {
    @ObservedObject var model: ArchiveViewModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ArchiveNSTableView()
        table.coordinator = context.coordinator
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .fullWidth
        table.rowSizeStyle = .default

        for col in Coordinator.columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.id))
            c.title = col.title
            c.width = col.width
            c.minWidth = 40
            c.sortDescriptorPrototype = NSSortDescriptor(key: col.id, ascending: true)
            if col.alignRight { c.headerCell.alignment = .right }
            // Block / Folders / Files: hidden until chosen from the header's menu.
            c.isHidden = col.hiddenByDefault
            table.addTableColumn(c)
        }
        // Column order, widths and visibility of the last window (all windows share them).
        Coordinator.restoreColumns(table)
        table.headerView?.menu = context.coordinator.makeHeaderMenu(for: table)

        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        context.coordinator.applySettings()
        context.coordinator.settingsObserver = NotificationCenter.default.addObserver(
            forName: AppSettings.didChange, object: nil, queue: .main) { [weak coordinator = context.coordinator] _ in
            MainActor.assumeIsolated { coordinator?.applySettings() }
        }
        table.menu = context.coordinator.makeContextMenu()
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.registerForDraggedTypes([.fileURL])
        table.draggingDestinationFeedbackStyle = .regular

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        context.coordinator.table = table
        DispatchQueue.main.async { table.window?.makeFirstResponder(table) }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.sync()
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate, NSMenuDelegate {
        struct Column {
            let id: String
            let title: String
            let width: CGFloat
            var alignRight = false
            var hiddenByDefault = false
        }

        static let columns: [Column] = [
            Column(id: "name", title: String(localized: "Name"), width: 280),
            Column(id: "size", title: String(localized: "Size"), width: 90, alignRight: true),
            Column(id: "packedSize", title: String(localized: "Packed Size"), width: 90, alignRight: true),
            Column(id: "modified", title: String(localized: "Modified"), width: 150),
            Column(id: "crc", title: String(localized: "CRC"), width: 80),
            Column(id: "encrypted", title: String(localized: "Encrypted"), width: 70),
            Column(id: "method", title: String(localized: "Method"), width: 120),
            Column(id: "attributes", title: String(localized: "Attributes"), width: 110),
            Column(id: "block", title: String(localized: "Block"), width: 60, alignRight: true, hiddenByDefault: true),
            Column(id: "folders", title: String(localized: "Folders"), width: 60, alignRight: true, hiddenByDefault: true),
            Column(id: "files", title: String(localized: "Files"), width: 60, alignRight: true, hiddenByDefault: true),
        ]

        var model: ArchiveViewModel
        weak var table: NSTableView?
        var settingsObserver: NSObjectProtocol?
        private var shownItems: [ArchiveNode] = []

        func node(atRow row: Int) -> ArchiveNode? {
            row >= 0 && row < shownItems.count ? shownItems[row] : nil
        }

        func row(of node: ArchiveNode) -> Int? {
            shownItems.firstIndex(of: node)
        }

        /// Settings › List options.
        func applySettings() {
            guard let table else { return }
            Self.iconCache.removeAll()
            shownItems = []
            sync()
            table.reloadData()
        }
        private var isSyncingSelection = false
        private let dragQueue: OperationQueue = {
            let q = OperationQueue()
            q.qualityOfService = .userInitiated
            return q
        }()
        private static var iconCache: [String: NSImage] = [:]
        private var dragTail: Task<Void, Never>?

        init(model: ArchiveViewModel) { self.model = model }

        func sync() {
            guard let table else { return }
            if shownItems.map(\.path) != model.items.map(\.path) || shownItems != model.items || lastFlat != model.flatView {
                shownItems = model.items
                lastFlat = model.flatView
                table.reloadData()
            }
            let wanted = IndexSet(shownItems.enumerated().filter { model.selection.contains($0.element.path) }.map(\.offset))
            if wanted != table.selectedRowIndexes {
                isSyncingSelection = true
                table.selectRowIndexes(wanted, byExtendingSelection: false)
                if let first = wanted.first { table.scrollRowToVisible(first) }
                isSyncingSelection = false
            }
            let sortId = model.sortKey.rawValue
            if table.sortDescriptors.first?.key != sortId || table.sortDescriptors.first?.ascending != model.sortAscending {
                table.sortDescriptors = [NSSortDescriptor(key: sortId, ascending: model.sortAscending)]
            }
        }

        private var lastFlat = false

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { shownItems.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let col = tableColumn, row < shownItems.count else { return nil }
            let id = col.identifier
            let cell: NSTableCellView
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                cell = reused
            } else {
                cell = NSTableCellView()
                cell.identifier = id
                let text = NSTextField(labelWithString: "")
                text.lineBreakMode = .byTruncatingMiddle
                text.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(text)
                cell.textField = text
                if id.rawValue == "name" {
                    let image = NSImageView()
                    image.imageScaling = .scaleProportionallyUpOrDown
                    image.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(image)
                    cell.imageView = image
                    NSLayoutConstraint.activate([
                        image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                        image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        image.widthAnchor.constraint(equalTo: image.heightAnchor),
                        image.heightAnchor.constraint(equalTo: cell.heightAnchor, constant: -2),
                        text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
                        text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                        text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    ])
                } else {
                    NSLayoutConstraint.activate([
                        text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                        text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                        text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    ])
                }
            }
            let tf = cell.textField!
            guard let node = node(atRow: row) else { return cell }
            tf.alignment = Self.columns.first { $0.id == id.rawValue }?.alignRight == true ? .right : .left
            tf.font = ["size", "packedSize", "crc", "block", "folders", "files"].contains(id.rawValue)
                ? .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) : .systemFont(ofSize: NSFont.systemFontSize)
            switch id.rawValue {
            case "name":
                tf.stringValue = model.displayName(node)
                cell.imageView?.image = Self.icon(for: node)
            case "size":
                tf.stringValue = Self.formatSize(node.size, node: node)
            case "packedSize":
                // Like 7-Zip on Windows: folders show a packed size only when it is known.
                if node.isDirectory {
                    tf.stringValue = node.packedSize > 0 ? Self.formatSize(node.packedSize, node: node) : ""
                } else {
                    tf.stringValue = node.entry?.packedSize.map { Self.formatSize($0, node: node) } ?? ""
                }
            case "modified":
                tf.stringValue = Self.formatDate(node)
            case "crc":
                tf.stringValue = node.crc ?? ""
            case "encrypted":
                tf.stringValue = node.encrypted ? "+" : "-"
            case "method":
                tf.stringValue = node.method ?? ""
            case "attributes":
                tf.stringValue = node.entry?.attributes ?? ""
            case "block":
                tf.stringValue = node.entry?.block ?? ""
            case "folders":
                tf.stringValue = node.isDirectory ? "\(node.folderCount)" : ""
            case "files":
                tf.stringValue = node.isDirectory ? "\(node.fileCount)" : ""
            default:
                tf.stringValue = ""
            }
            return cell
        }

        private static let numberFormatter: NumberFormatter = {
            let f = NumberFormatter()
            f.numberStyle = .decimal
            return f
        }()

        static func formatSize(_ size: UInt64, node: ArchiveNode) -> String {
            numberFormatter.string(from: NSNumber(value: size)) ?? "\(size)"
        }

        static func icon(for node: ArchiveNode) -> NSImage {
            let real = AppSettings.showRealIcons
            let key = node.isDirectory ? "/folder" : (real ? (node.name as NSString).pathExtension.lowercased() : "/file")
            if let cached = iconCache[key] { return cached }
            let type: UTType = node.isDirectory ? .folder : (real ? (UTType(filenameExtension: key) ?? .data) : .data)
            let img = NSWorkspace.shared.icon(for: type)
            img.size = NSSize(width: 16, height: 16)
            iconCache[key] = img
            return img
        }

        /// Modified column as in Finder: "Today at 10:22", "3 Dec 2026 at 10:22".
        private static let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            f.doesRelativeDateFormatting = true
            return f
        }()

        static func formatDate(_ node: ArchiveNode) -> String {
            node.modified.map(dateFormatter.string(from:)) ?? ""
        }

        // MARK: Selection / sorting

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let table else { return }
            let paths = table.selectedRowIndexes.compactMap { node(atRow: $0)?.path }
            // selectedRow: the row the user selected last (the focused item).
            model.focusedPath = node(atRow: table.selectedRow)?.path
            model.selection = Set(paths)
            (table as? ArchiveNSTableView)?.selectionChangedForQuickLook()
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key, let sk = SortKey(rawValue: key) else { return }
            if model.sortKey != sk { model.sortKey = sk }
            if model.sortAscending != d.ascending { model.sortAscending = d.ascending }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0 else { return }
            if let node = node(atRow: row) { model.open(node) }
        }

        // MARK: Drag out (file promises)

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard let node = node(atRow: row) else { return nil }
            let type: UTType = node.isDirectory ? .folder : (UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data)
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = node.path
            return provider
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                       forRowIndexes rowIndexes: IndexSet) {
            model.dragOverwriteMode = nil
            model.dragWarnings = []
        }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            let path = provider.userInfo as? String ?? "item"
            return (path as NSString).lastPathComponent
        }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                             completionHandler: @escaping (Error?) -> Void) {
            let path = provider.userInfo as? String ?? ""
            Task { @MainActor in
                // One item at a time, so an answer "to All" in the replace dialog applies to the rest.
                let previous = self.dragTail
                let model = self.model
                model.dragPending += 1
                let task = Task { @MainActor in
                    await previous?.value
                    defer {
                        // Warnings of all items in one alert, after the last one.
                        model.dragPending -= 1
                        if model.dragPending == 0, !model.dragWarnings.isEmpty {
                            ArchiveViewModel.showWarnings(model.dragWarnings.joined(separator: "\n"), window: model.window)
                            model.dragWarnings = []
                        }
                    }
                    guard let node = model.listing?.node(at: path) else {
                        completionHandler(SevenZipError.failed(code: 0, message: String(localized: "Item not found")))
                        return
                    }
                    do {
                        let r = try await model.extractForDrag(node, into: url.deletingLastPathComponent())
                        if r.hasWarnings { model.dragWarnings.append(ArchiveViewModel.summary(r)) }
                        completionHandler(nil)
                    } catch {
                        completionHandler(error)
                        Prompts.showError(error, title: String(localized: "Cannot copy \(node.name)"), window: self.model.window)
                    }
                }
                self.dragTail = task
            }
        }

        nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
            MainActor.assumeIsolated { dragQueue }
        }

        // MARK: Drop in

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            if info.draggingSource as? NSTableView === tableView { return [] }
            guard model.canAddFiles else { return [] }
            // Onto a folder row: into that folder; anywhere else: into the current folder.
            if dropOperation != .on || !(node(atRow: row)?.isDirectory ?? false) {
                tableView.setDropRow(-1, dropOperation: .on)
            }
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            let folder = dropOperation == .on ? node(atRow: row).flatMap { $0.isDirectory ? $0.path : nil } : nil
            model.addFiles(urls, into: folder)
            return true
        }

        // MARK: Menus

        func makeContextMenu() -> NSMenu {
            let m = NSMenu()
            m.delegate = self
            return m
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            let clicked = table.clickedRow
            if clicked >= 0, !table.selectedRowIndexes.contains(clicked) {
                table.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
            }
            let sel = model.selectedNodes
            func add(_ title: String, _ sel: Selector, enabled: Bool = true) {
                let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
                item.isEnabled = enabled
                menu.addItem(item)
            }
            typealias W = ArchiveWindowController
            let files = sel.filter { !$0.isDirectory }
            add(String(localized: "Open"), #selector(W.openSelected(_:)), enabled: !sel.isEmpty)
            add(String(localized: "Open Inside"), #selector(W.openInside(_:)), enabled: sel.count == 1 && files.count == 1)
            let openWith = NSMenuItem(title: String(localized: "Open With"), action: nil, keyEquivalent: "")
            openWith.submenu = OpenWithMenu.make(for: files)
            openWith.isEnabled = !files.isEmpty
            menu.addItem(openWith)
            add(String(localized: "Quick Look"), #selector(W.quickLook(_:)), enabled: !files.isEmpty)
            menu.addItem(.separator())
            add(String(localized: "Rename"), #selector(W.rename(_:)), enabled: model.canModify && sel.count == 1)
            add(String(localized: "Delete"), #selector(W.delete(_:)), enabled: model.canDelete && !sel.isEmpty)
            menu.addItem(.separator())
            add(String(localized: "Extract…"), #selector(W.extract(_:)))
            add(String(localized: "Test"), #selector(W.test(_:)))
            menu.addItem(.separator())
            add(String(localized: "Get Info"), #selector(W.info(_:)))
            add(String(localized: "Comment…"), #selector(W.comment(_:)))
            menu.addItem(ChecksumMethod.menuItem())
            menu.addItem(.separator())
            add(String(localized: "Create Folder"), #selector(W.newFolder(_:)), enabled: model.canAddFiles)
        }

        func makeHeaderMenu(for table: NSTableView) -> NSMenu {
            let m = NSMenu()
            for col in table.tableColumns where col.identifier.rawValue != "name" {
                let item = NSMenuItem(title: col.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = col
                item.state = col.isHidden ? .off : .on
                m.addItem(item)
            }
            return m
        }

        @objc func toggleColumn(_ sender: NSMenuItem) {
            guard let col = sender.representedObject as? NSTableColumn else { return }
            col.isHidden.toggle()
            sender.state = col.isHidden ? .off : .on
            if let table { Self.saveColumns(table) }
        }

        // MARK: Column layout memory

        static let columnsKey = "ArchiveTableColumns"

        static func saveColumns(_ table: NSTableView) {
            let layout: [[String: Any]] = table.tableColumns.map {
                ["id": $0.identifier.rawValue, "width": Double($0.width), "hidden": $0.isHidden]
            }
            UserDefaults.standard.set(layout, forKey: columnsKey)
        }

        static func restoreColumns(_ table: NSTableView) {
            guard let layout = UserDefaults.standard.array(forKey: columnsKey) as? [[String: Any]] else { return }
            for (target, entry) in layout.enumerated() {
                guard let id = entry["id"] as? String,
                      let from = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == id }) else { continue }
                let col = table.tableColumns[from]
                if let w = entry["width"] as? Double { col.width = max(col.minWidth, CGFloat(w)) }
                col.isHidden = id != "name" && (entry["hidden"] as? Bool ?? col.isHidden)
                if from != target, target < table.numberOfColumns { table.moveColumn(from, toColumn: target) }
            }
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            if let table { Self.saveColumns(table) }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            if let table { Self.saveColumns(table) }
        }
    }
}

/// Table subclass: keyboard shortcuts and Quick Look panel control.
final class ArchiveNSTableView: NSTableView, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    weak var coordinator: ArchiveTableView.Coordinator?
    private var previewURLs: [URL] = []

    private var model: ArchiveViewModel? { coordinator?.model }

    /// Finder keys: Return (or F2, as in 7-Zip) renames, ⌘↓ opens, ⌘↑ goes up, Space is Quick Look,
    /// ⌘⌫ deletes. (⌘[ / ⌘] and the rest come from the menus.)
    override func keyDown(with event: NSEvent) {
        guard let model else { return super.keyDown(with: event) }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 36 where flags.isEmpty, 76 where flags.isEmpty, 120 where flags.isEmpty: // Return, Enter, F2
            if model.canModify && model.selectedNodes.count == 1 { model.renameSelection() } else { NSSound.beep() }
        case 49 where flags.isEmpty: // Space
            toggleQuickLook()
        case 51 where flags == .command: // Cmd-Delete
            if model.canDelete && !model.selectedNodes.isEmpty { model.deleteSelection() } else { NSSound.beep() }
        case 125 where flags == .command: // Cmd-Down
            model.openSelection()
        case 126 where flags == .command: // Cmd-Up
            model.goUp()
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: Quick Look

    func toggleQuickLook() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard let model else { return }
        let pathsForPreview = model.selectedNodes.filter { !$0.isDirectory }.map(\.path)
        Task { @MainActor in
            let urls = await model.prepareQuickLook()
            guard !urls.isEmpty, let window = self.window else { return }
            self.previewURLs = urls
            self.previewPaths = pathsForPreview
            // The panel finds its controller through the key window's responder
            // chain, so make sure this table is first responder of the key window
            // (a progress panel may have taken key status during extraction).
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(self)
            guard let panel = QLPreviewPanel.shared() else { return }
            panel.updateController()
            if panel.dataSource !== self {
                // Fallback when the responder chain did not reach us.
                panel.dataSource = self
                panel.delegate = self
            }
            panel.reloadData()
            panel.currentPreviewItemIndex = 0
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Archive paths of `previewURLs`, same order (to find their rows).
    private var previewPaths: [String] = []
    private var previewUpdate: Task<Void, Never>?

    /// While the panel shows our files: preview the new selection (as Finder does).
    func selectionChangedForQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
              panel.dataSource === self, let model else { return }
        let paths = model.selectedNodes.filter { !$0.isDirectory }.map(\.path)
        guard !paths.isEmpty, paths != previewPaths else { return }
        previewUpdate?.cancel()
        previewUpdate = Task { @MainActor in
            // Arrow keys held down: extract only where the selection stops.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, model.selectedNodes.filter({ !$0.isDirectory }).map(\.path) == paths else { return }
            let urls = await model.prepareQuickLook()
            guard !Task.isCancelled, !urls.isEmpty, panel.dataSource === self else { return }
            self.previewURLs = urls
            self.previewPaths = paths
            panel.reloadData()
            panel.currentPreviewItemIndex = 0
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !previewURLs.isEmpty }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        if panel.dataSource === self { panel.dataSource = nil }
        if panel.delegate === self { panel.delegate = nil }
    }

    /// Zoom the panel out of the selected row's icon (and let it position itself near it).
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let window, let url = item as? URL ?? (item as? NSURL) as URL?,
              let index = previewURLs.firstIndex(of: url) else { return .zero }
        guard index < previewPaths.count,
              let node = model?.items.first(where: { $0.path == previewPaths[index] }),
              let row = coordinator?.row(of: node),
              row < numberOfRows, visibleRect.intersects(rect(ofRow: row)) else { return .zero }
        let cell = frameOfCell(atColumn: 0, row: row)
        let iconRect = NSRect(x: cell.minX + 2, y: cell.midY - 8, width: 16, height: 16)
        return window.convertToScreen(convert(iconRect, to: nil))
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard index >= 0, index < previewURLs.count else { return nil }
        return previewURLs[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        switch event.keyCode {
        case 49: // Space
            panel.orderOut(nil)
            return true
        case 125, 126: // Up / Down move the list's selection; the preview follows.
            keyDown(with: event)
            return true
        default:
            return false
        }
    }
}
