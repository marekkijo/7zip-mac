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
        table.autosaveName = "ArchiveTable"
        table.autosaveTableColumns = true

        for col in Coordinator.columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.id))
            c.title = col.title
            c.width = col.width
            c.minWidth = 40
            c.sortDescriptorPrototype = NSSortDescriptor(key: col.id, ascending: true)
            if col.alignRight { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.headerView?.menu = context.coordinator.makeHeaderMenu(for: table)

        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        table.action = #selector(Coordinator.clicked(_:))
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
            Column(id: "block", title: String(localized: "Block"), width: 60, alignRight: true),
            Column(id: "folders", title: String(localized: "Folders"), width: 60, alignRight: true),
            Column(id: "files", title: String(localized: "Files"), width: 60, alignRight: true),
        ]

        var model: ArchiveViewModel
        weak var table: NSTableView?
        var settingsObserver: NSObjectProtocol?
        private var shownItems: [ArchiveNode] = []
        /// Settings › List: a ".." row above the items (not in the archive's root).
        private var parentRow = false
        private var rowOffset: Int { parentRow ? 1 : 0 }

        /// The node shown in `row` (nil for the ".." row).
        func node(atRow row: Int) -> ArchiveNode? {
            let i = row - rowOffset
            return i >= 0 && i < shownItems.count ? shownItems[i] : nil
        }

        func row(of node: ArchiveNode) -> Int? {
            shownItems.firstIndex(of: node).map { $0 + rowOffset }
        }

        /// Settings › List and View menu options.
        func applySettings() {
            guard let table else { return }
            table.gridStyleMask = AppSettings.showGridLines ? [.solidHorizontalGridLineMask, .solidVerticalGridLineMask] : []
            table.usesAlternatingRowBackgroundColors = !AppSettings.showGridLines
            table.rowSizeStyle = AppSettings.largeIcons ? .large : .default
            if AppSettings.largeIcons { table.rowHeight = 36 }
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
        private static var dateFormatters: [String: DateFormatter] = [:]

        init(model: ArchiveViewModel) { self.model = model }

        func sync() {
            guard let table else { return }
            let wantParent = AppSettings.showParentItem && model.listing != nil
                && (model.currentFolder?.parent != nil || model.isNested)
            if shownItems.map(\.path) != model.items.map(\.path) || shownItems != model.items || wantParent != parentRow
                || lastFlat != model.flatView {
                shownItems = model.items
                parentRow = wantParent
                lastFlat = model.flatView
                table.reloadData()
            }
            let wanted = IndexSet(shownItems.enumerated().filter { model.selection.contains($0.element.path) }.map { $0.offset + rowOffset })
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

        func numberOfRows(in tableView: NSTableView) -> Int { shownItems.count + rowOffset }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let col = tableColumn, row < shownItems.count + rowOffset else { return nil }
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
            guard let node = node(atRow: row) else {
                // ".." row
                tf.stringValue = id.rawValue == "name" ? ".." : ""
                tf.alignment = .left
                cell.imageView?.image = id.rawValue == "name" ? Self.parentIcon : nil
                return cell
            }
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
            let side: CGFloat = AppSettings.largeIcons ? 32 : 16
            img.size = NSSize(width: side, height: side)
            iconCache[key] = img
            return img
        }

        static var parentIcon: NSImage? {
            NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: "..")
        }

        /// Modified column per View › Time (date / minutes / seconds / 7 digits, local or UTC).
        static func formatDate(_ node: ArchiveNode) -> String {
            let format = AppSettings.dateFormat
            if format == .full, !AppSettings.dateUTC, let raw = node.entry?.modifiedText, !raw.isEmpty { return raw }
            guard let date = node.modified else { return "" }
            let pattern: String
            switch format {
            case .date: pattern = "yyyy-MM-dd"
            case .minutes: pattern = "yyyy-MM-dd HH:mm"
            case .seconds: pattern = "yyyy-MM-dd HH:mm:ss"
            case .full: pattern = "yyyy-MM-dd HH:mm:ss.SSS"
            }
            let key = pattern + (AppSettings.dateUTC ? "Z" : "")
            let f = dateFormatters[key] ?? {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.timeZone = AppSettings.dateUTC ? TimeZone(identifier: "UTC") : .current
                f.dateFormat = pattern
                dateFormatters[key] = f
                return f
            }()
            return f.string(from: date) + (AppSettings.dateUTC ? " UTC" : "")
        }

        // MARK: Selection / sorting

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let table else { return }
            let paths = table.selectedRowIndexes.compactMap { node(atRow: $0)?.path }
            model.selection = Set(paths)
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key, let sk = SortKey(rawValue: key) else { return }
            if model.sortKey != sk { model.sortKey = sk }
            if model.sortAscending != d.ascending { model.sortAscending = d.ascending }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0 else { return }
            if let node = node(atRow: row) { model.open(node) } else if parentRow && row == 0 { model.goUp() }
        }

        /// Settings › List › Single-click to open an item.
        @objc func clicked(_ sender: NSTableView) {
            guard AppSettings.singleClickOpen, NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty else { return }
            doubleClicked(sender)
        }

        // MARK: Drag out (file promises)

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard let node = node(atRow: row) else { return nil }
            let type: UTType = node.isDirectory ? .folder : (UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data)
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = node.path
            return provider
        }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            let path = provider.userInfo as? String ?? "item"
            return (path as NSString).lastPathComponent
        }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                             completionHandler: @escaping (Error?) -> Void) {
            let path = provider.userInfo as? String ?? ""
            Task { @MainActor in
                guard let node = self.model.listing?.node(at: path) else {
                    completionHandler(SevenZipError.failed(code: 0, message: String(localized: "Item not found")))
                    return
                }
                do {
                    try await self.model.extractForDrag(node, into: url.deletingLastPathComponent())
                    completionHandler(nil)
                } catch {
                    completionHandler(error)
                    Prompts.showError(error, title: String(localized: "Cannot copy \(node.name)"), window: self.model.window)
                }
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
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            model.addFiles(urls)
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
            add(String(localized: "Open Inside"), #selector(W.openInside(_:)), enabled: sel.count == 1)
            add(String(localized: "Open Inside *"), #selector(W.openInsideAny(_:)), enabled: sel.count == 1)
            add(String(localized: "Open Inside #"), #selector(W.openInsideParser(_:)), enabled: sel.count == 1)
            add(String(localized: "Open Outside"), #selector(W.openOutside(_:)), enabled: !files.isEmpty)
            add(String(localized: "View"), #selector(W.view(_:)), enabled: !files.isEmpty)
            add(String(localized: "Edit"), #selector(W.edit(_:)), enabled: !files.isEmpty)
            if files.count == 2 { add(String(localized: "Diff"), #selector(W.diff(_:))) }
            menu.addItem(.separator())
            add(String(localized: "Rename"), #selector(W.rename(_:)), enabled: model.canModify && sel.count == 1)
            add(String(localized: "Copy To…"), #selector(W.copyTo(_:)), enabled: !model.items.isEmpty)
            add(String(localized: "Move To…"), #selector(W.moveTo(_:)), enabled: model.canModify && !model.items.isEmpty)
            add(String(localized: "Delete"), #selector(W.delete(_:)), enabled: model.canModify && !sel.isEmpty)
            menu.addItem(.separator())
            add(String(localized: "Extract…"), #selector(W.extract(_:)))
            add(String(localized: "Test"), #selector(W.test(_:)))
            menu.addItem(.separator())
            add(String(localized: "Properties"), #selector(W.info(_:)))
            add(String(localized: "Comment…"), #selector(W.comment(_:)))
            menu.addItem(ChecksumMethod.menuItem())
            menu.addItem(.separator())
            add(String(localized: "Create Folder"), #selector(W.newFolder(_:)), enabled: model.canAddFiles)
            add(String(localized: "Create File"), #selector(W.createFile(_:)), enabled: model.canAddFiles)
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
        }
    }
}

/// Table subclass: keyboard shortcuts and Quick Look panel control.
final class ArchiveNSTableView: NSTableView, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    weak var coordinator: ArchiveTableView.Coordinator?
    private var previewURLs: [URL] = []

    private var model: ArchiveViewModel? { coordinator?.model }

    override func keyDown(with event: NSEvent) {
        guard let model else { return super.keyDown(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 36, 76 where flags.contains(.shift): // Shift-Return: Open Outside
            model.selectedNodes.filter { !$0.isDirectory }.forEach { model.openOutside($0) }
        case 36, 76: // Return, Enter (on the ".." row: up)
            if model.selection.isEmpty, selectedRow == 0, AppSettings.showParentItem { model.goUp() } else { model.openSelection() }
        case 49 where flags.isEmpty: // Space
            toggleQuickLook()
        case 51 where flags.isEmpty || flags == .command: // Delete / Cmd-Delete
            if model.canModify && !model.selectedNodes.isEmpty { model.deleteSelection() } else if flags.isEmpty { model.goUp() }
        case 125 where flags.contains(.command): // Cmd-Down
            model.openSelection()
        case 126 where flags.contains(.command): // Cmd-Up
            model.goUp()
        case 120: // F2
            model.renameSelection()
        case 99: // F3: View
            (window?.windowController as? ArchiveWindowController)?.view(nil)
        case 118: // F4: Edit
            model.editSelection()
        case 96: // F5: Copy To
            model.copyTo(move: false)
        case 97: // F6: Move To
            model.copyTo(move: true)
        case 98: // F7: Create Folder
            model.createFolder()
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
        if event.type == .keyDown, event.keyCode == 49 {
            panel.orderOut(nil)
            return true
        }
        return false
    }
}
