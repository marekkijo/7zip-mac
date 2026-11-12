import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SevenZipKit

enum SortKey: String {
    case name, size, packedSize, modified, crc, encrypted, method
}

/// A file extracted to a temp folder and opened in another app; changes are
/// offered back to the archive.
struct WatchedFile {
    let archivePath: String
    let root: URL
    let fileURL: URL
    var modified: Date?
}

/// What the Extract dialog was opened for.
struct ExtractRequest: Identifiable {
    let id = UUID()
    /// Selected nodes (empty = whole archive).
    var selection: [ArchiveNode]
    var baseFolder: String
}

@MainActor
final class ArchiveViewModel: ObservableObject {
    let archiveURL: URL
    let engine: SevenZipEngine
    weak var document: ArchiveDocument?
    weak var window: NSWindow?

    @Published private(set) var listing: ArchiveListing?
    @Published private(set) var currentFolder: ArchiveNode?
    @Published private(set) var items: [ArchiveNode] = []
    @Published var selection: Set<String> = []
    @Published private(set) var isLoading = false
    @Published private(set) var isBusy = false
    @Published private(set) var loadError: String?
    @Published var sortKey: SortKey = .name { didSet { resort() } }
    @Published var sortAscending = true { didSet { resort() } }
    @Published var extractRequest: ExtractRequest?
    @Published var showInfo = false
    @Published var filterText = "" { didSet { resort() } }

    private(set) var password: String?
    private(set) var headersEncrypted = false
    private var tempDirectories: [URL] = []
    private var watched: [WatchedFile] = []
    private var watchTimer: Timer?
    private var askingAboutWatched = false
    private var lastDiskModification: Date?
    private var activationObserver: NSObjectProtocol?
    private var hasLoadedOnce = false
    /// Cached at load time (validation runs very often; don't touch the disk there).
    private var archiveIsWritable = false

    init(archiveURL: URL, engine: SevenZipEngine) {
        self.archiveURL = archiveURL
        self.engine = engine
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkWatchedFiles() }
        }
    }

    deinit {
        if let o = activationObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: Derived state

    var archiveName: String { archiveURL.lastPathComponent }
    var currentPath: String { currentFolder?.path ?? "" }

    /// Archives opened from inside another archive live in the temp folder;
    /// changes to them would be lost, so they are read-only.
    var isNestedCopy: Bool {
        archiveURL.standardizedFileURL.path.hasPrefix(AppSettings.tempRoot.standardizedFileURL.path)
    }

    /// Name of the archive a nested copy was extracted from (path of the temp copy -> parent name).
    private static var nestedParents: [String: String] = [:]
    var nestedParentName: String? { Self.nestedParents[archiveURL.standardizedFileURL.path] }

    /// Files opened from this archive can't be written back (nested copy, read-only
    /// format, multi-volume, no write access), so they are handed out read-only.
    private var opensFilesReadOnly: Bool { !canModify }

    /// Makes a temp copy read-only (r--r--r--) so editors refuse to save instead
    /// of silently saving into a copy that is thrown away.
    private static func makeReadOnly(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
    }

    var isMultiVolume: Bool {
        archiveURL.pathExtension == "001" || (listing?.property("Volumes").map { $0 != "1" } ?? false)
    }

    var canModify: Bool {
        guard let listing, listing.isUpdatable, !isNestedCopy, !isMultiVolume else { return false }
        return archiveIsWritable
    }

    /// Whether files can be added (single-stream formats hold exactly one file).
    var canAddFiles: Bool {
        guard canModify, let t = listing?.type?.lowercased() else { return false }
        return ["7z", "zip", "tar", "wim"].contains(t)
    }

    var selectedNodes: [ArchiveNode] {
        items.filter { selection.contains($0.path) }
    }

    /// Item filter arguments for 7zz (single-stream archives have unnamed items).
    func itemArgs(_ nodes: [ArchiveNode]) -> [String] {
        listing?.isSingleStream == true ? [] : nodes.map(\.path)
    }

    var updateContext: UpdateContext {
        UpdateContext(password: password, encryptHeaders: headersEncrypted)
    }

    var statusText: String {
        let sel = selectedNodes
        if sel.isEmpty {
            return items.count == 1 ? String(localized: "1 object") : String(localized: "\(items.count) objects")
        }
        let size = sel.reduce(UInt64(0)) { $0 &+ $1.size }
        return sel.count == 1 ? String(localized: "1 object selected — \(SizeFormat.human(size))")
                              : String(localized: "\(sel.count) objects selected — \(SizeFormat.human(size))")
    }

    // MARK: Loading

    func reload() {
        Task { await load() }
    }

    func reloadIfChangedOnDisk() {
        let url = archiveURL
        Task {
            let mod = await Task.detached(priority: .utility) {
                (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            }.value
            if mod != lastDiskModification, !isBusy { reload() }
        }
    }

    func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        let previousPath = currentPath
        do {
            let listing = try await withPassword(title: String(localized: "Opening \(archiveName)…"), showsWrongPasswordError: true) { pw, c in
                try await self.engine.list(archive: self.archiveURL, password: pw, job: c.job)
            } passwordEntered: { _ in
                self.headersEncrypted = true
            }
            let url = archiveURL
            let (mod, writable) = await Task.detached(priority: .userInitiated) {
                ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date,
                 FileManager.default.isWritableFile(atPath: url.path))
            }.value
            lastDiskModification = mod
            archiveIsWritable = writable
            self.listing = listing
            let folder = listing.node(at: previousPath) ?? listing.root
            setFolder(folder, keepSelection: true)
            hasLoadedOnce = true
            if !listing.warnings.isEmpty, listing.entries.isEmpty {
                loadError = listing.warnings.joined(separator: "\n")
            }
        } catch SevenZipError.cancelled {
            if !hasLoadedOnce {
                loadError = String(localized: "The archive could not be opened because no password was entered.")
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Runs `body` with the known password, asking again on a wrong password.
    @discardableResult
    func withPassword<T>(title: String, showsWrongPasswordError: Bool = true,
                         _ body: @escaping (String?, OperationController) async throws -> T,
                         passwordEntered: ((String) -> Void)? = nil) async throws -> T {
        isBusy = true
        defer { isBusy = false }
        return try await OperationController.run(title: title, parent: window) { c in
            var pw = self.password
            while true {
                do {
                    let result = try await body(pw, c)
                    if let entered = c.enteredPassword, self.password != entered {
                        self.password = entered
                        passwordEntered?(entered)
                    } else if let pw, self.password == nil {
                        self.password = pw
                        passwordEntered?(pw)
                    }
                    return result
                } catch SevenZipError.wrongPassword {
                    c.passwordPromptMessage = String(localized: "Wrong password. Enter password")
                    guard let newPw = await c.askPassword() else { throw SevenZipError.cancelled }
                    pw = newPw
                }
            }
        }
    }

    // MARK: Navigation

    func setFolder(_ folder: ArchiveNode, keepSelection: Bool = false) {
        let changed = folder.path != currentFolder?.path
        currentFolder = folder
        if changed || !keepSelection { selection = [] }
        resort()
        if !keepSelection, let w = window { w.title = title(for: folder) }
        window?.title = title(for: folder)
        let existing = Set(items.map(\.path))
        selection = selection.intersection(existing)
    }

    private func title(for folder: ArchiveNode) -> String {
        windowTitle(displayName: archiveName, folder: folder)
    }

    /// "name.7z — folder/sub — Read-only copy".
    func windowTitle(displayName: String, folder: ArchiveNode? = nil) -> String {
        var parts = [displayName]
        let path = (folder ?? currentFolder)?.path ?? ""
        if !path.isEmpty { parts.append(path) }
        if isNestedCopy { parts.append(String(localized: "Read-only copy")) }
        return parts.joined(separator: " — ")
    }

    func goUp() {
        guard let parent = currentFolder?.parent else { return }
        let from = currentFolder?.path
        setFolder(parent)
        if let from { selection = [from] }
    }

    func navigate(toPath path: String) {
        guard let node = listing?.node(at: path) else { return }
        setFolder(node)
    }

    private func resort() {
        guard let folder = currentFolder else { items = []; return }
        var list = folder.children
        let f = filterText.trimmingCharacters(in: .whitespaces)
        if !f.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(f) } }
        let asc = sortAscending
        list.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            let r: ComparisonResult
            switch sortKey {
            case .name: r = a.name.localizedStandardCompare(b.name)
            case .size: r = Self.cmp(a.size, b.size)
            case .packedSize: r = Self.cmp(a.packedSize, b.packedSize)
            case .modified: r = Self.cmp(a.modified ?? .distantPast, b.modified ?? .distantPast)
            case .crc: r = (a.crc ?? "").compare(b.crc ?? "")
            case .encrypted: r = Self.cmp(a.encrypted ? 1 : 0, b.encrypted ? 1 : 0)
            case .method: r = (a.method ?? "").compare(b.method ?? "")
            }
            if r == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return asc ? r == .orderedAscending : r == .orderedDescending
        }
        items = list
    }

    private static func cmp<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    // MARK: Opening items

    static var archiveExtensions: Set<String> { ArchiveFormats.extensions }

    /// Double-click / Return: enter folders, open nested archives inside, open files with their app.
    func open(_ node: ArchiveNode) {
        if node.isDirectory {
            setFolder(node)
        } else if Self.archiveExtensions.contains((node.name as NSString).pathExtension.lowercased()) {
            openInside(node)
        } else {
            openOutside(node)
        }
    }

    func openSelection() {
        let sel = selectedNodes
        if sel.count == 1 { open(sel[0]) } else { sel.filter { !$0.isDirectory }.forEach(openOutside) }
    }

    /// Extracts to a temp folder and opens the copy as a nested archive window.
    func openInside(_ node: ArchiveNode) {
        guard !node.isDirectory else { setFolder(node); return }
        Task {
            guard let (_, urls) = await extractToTemp([node]), let url = urls.first else { return }
            // The nested archive is a temp copy: read-only, and changes are never chained
            // back into this archive.
            Self.makeReadOnly(url)
            Self.nestedParents[url.standardizedFileURL.path] = nestedParentName.map { "\($0) › \(archiveName)" } ?? archiveName
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { Prompts.showError(error, title: String(localized: "Cannot open \(node.name) as an archive"), window: self.window) }
            }
        }
    }

    /// Extracts to a temp folder and opens with the default app; watches for edits.
    func openOutside(_ node: ArchiveNode) {
        guard !node.isDirectory else { return }
        Task {
            guard let (root, urls) = await extractToTemp([node]), let url = urls.first else { return }
            let mod = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            if opensFilesReadOnly {
                Self.makeReadOnly(url)
            } else {
                watched.append(WatchedFile(archivePath: node.path, root: root, fileURL: url, modified: mod))
                startWatchTimer()
            }
            NSWorkspace.shared.open(url)
        }
    }

    /// Extracts nodes (full paths) to a fresh temp dir. Returns the root and file URLs.
    func extractToTemp(_ nodes: [ArchiveNode], title: String? = nil) async -> (URL, [URL])? {
        let root = AppSettings.makeTempDirectory()
        tempDirectories.append(root)
        do {
            try await withPassword(title: title ?? String(localized: "Extracting \(nodes.first?.name ?? "")…")) { pw, c in
                try await self.engine.extract(archive: self.archiveURL, items: self.itemArgs(nodes), to: root,
                                              pathMode: .fullPaths, overwrite: .overwrite, password: pw, job: c.job)
            }
            return (root, nodes.map { root.appendingPathComponent($0.path) })
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot extract"), window: window)
            return nil
        }
    }

    // MARK: Watching edited files

    private func startWatchTimer() {
        guard watchTimer == nil else { return }
        watchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkWatchedFiles() }
        }
    }

    func checkWatchedFiles() {
        guard !askingAboutWatched, !isBusy, !watched.isEmpty else { return }
        for i in watched.indices {
            let w = watched[i]
            let mod = (try? FileManager.default.attributesOfItem(atPath: w.fileURL.path)[.modificationDate]) as? Date
            guard let mod, mod != w.modified else { continue }
            watched[i].modified = mod
            askingAboutWatched = true
            Task {
                defer { self.askingAboutWatched = false }
                let ok = await Prompts.confirm(String(localized: "File “\(w.fileURL.lastPathComponent)” was modified."),
                                               info: String(localized: "Do you want to update it in the archive “\(archiveName)”?"),
                                               ok: String(localized: "Update"), window: window)
                guard ok else { return }
                do {
                    try await withPassword(title: String(localized: "Updating \(archiveName)…")) { pw, c in
                        try await self.engine.update(archive: self.archiveURL, root: w.root, relativePaths: [w.archivePath],
                                                     context: UpdateContext(password: pw, encryptHeaders: self.headersEncrypted),
                                                     job: c.job)
                    }
                    await load()
                } catch {
                    Prompts.showError(error, title: String(localized: "Cannot update the archive"), window: window)
                }
            }
            return
        }
    }

    // MARK: Commands

    func showExtractDialog(selectionOnly: Bool) {
        let sel = selectionOnly ? selectedNodes : []
        extractRequest = ExtractRequest(selection: sel, baseFolder: currentPath)
    }

    struct ExtractSettings {
        var destination: URL
        var pathMode: PathMode
        var overwrite: OverwriteMode
        var eliminateDuplicateRoot: Bool
        var password: String?
        var openFolderWhenDone: Bool
    }

    func extract(_ request: ExtractRequest, settings: ExtractSettings) {
        if let pw = settings.password, !pw.isEmpty { password = pw }
        Task {
            var dest = settings.destination
            let all = request.selection.isEmpty
            // Eliminate duplication of root folder: "dest/foo" + archive root "foo/" -> extract into dest's parent.
            if settings.eliminateDuplicateRoot, settings.pathMode == .fullPaths {
                let rootName: String? = all ? listing?.singleRootFolderName
                    : (request.selection.count == 1 && request.selection[0].isDirectory ? request.selection[0].name : nil)
                if let rootName, rootName == dest.lastPathComponent {
                    dest = dest.deletingLastPathComponent()
                }
            }
            let target = dest
            do {
                let result = try await withPassword(title: String(localized: "Extracting \(archiveName)…")) { pw, c in
                    if all {
                        return try await self.engine.extract(archive: self.archiveURL, to: target, pathMode: settings.pathMode,
                                                             overwrite: settings.overwrite, password: pw, job: c.job)
                    } else if settings.pathMode == .fullPaths {
                        return try await self.engine.extractRelative(archive: self.archiveURL, items: self.itemArgs(request.selection),
                                                                     baseFolder: request.baseFolder, to: target,
                                                                     overwrite: settings.overwrite, password: pw, job: c.job)
                    } else {
                        return try await self.engine.extract(archive: self.archiveURL, items: self.itemArgs(request.selection),
                                                             to: target, pathMode: .noPaths, overwrite: settings.overwrite,
                                                             password: pw, job: c.job)
                    }
                }
                if result.hasWarnings {
                    Prompts.showError(SevenZipError.failed(code: 1, message: String(localized: "Completed with warnings:\n") +
                        Self.summary(result)), title: String(localized: "Warnings"), window: window)
                }
                if settings.openFolderWhenDone {
                    NSWorkspace.shared.activateFileViewerSelecting([settings.destination])
                }
            } catch {
                Prompts.showError(error, title: String(localized: "Extraction failed"), window: window)
            }
        }
    }

    static func summary(_ r: CommandResult) -> String {
        let lines = (r.errorOutput + "\n" + r.output).split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.filter { $0.contains("WARNING") || $0.contains("ERROR") || $0.hasPrefix("Warnings") }.prefix(20)
            .joined(separator: "\n")
    }

    func test() {
        let sel = selectedNodes
        Task {
            do {
                let result = try await withPassword(title: String(localized: "Testing \(archiveName)…")) { pw, c in
                    try await self.engine.test(archive: self.archiveURL, items: self.itemArgs(sel), password: pw, job: c.job)
                }
                let alert = NSAlert()
                alert.messageText = result.hasWarnings ? String(localized: "Testing finished with warnings") : String(localized: "There are no errors")
                let interesting = result.output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { l in ["Folders:", "Files:", "Size:", "Compressed:", "Everything is Ok", "WARNING", "Warnings"].contains { l.hasPrefix($0) } }
                alert.informativeText = ([archiveName] + interesting).joined(separator: "\n")
                if let w = window { alert.beginSheetModal(for: w, completionHandler: nil) } else { alert.runModal() }
            } catch {
                Prompts.showError(error, title: String(localized: "Test failed"), window: window)
            }
        }
    }

    func deleteSelection() {
        let sel = selectedNodes
        guard canModify, !sel.isEmpty else { return }
        Task {
            let single = sel.count == 1
            let question = single ? String(localized: "Are you sure you want to delete “\(sel[0].name)”?")
                                  : String(localized: "Are you sure you want to delete these \(sel.count) items?")
            let info = single
                ? String(localized: "It will be removed from the archive. This cannot be undone.")
                : String(localized: "They will be removed from the archive. This cannot be undone.")
            guard await Prompts.confirm(question,
                                        info: info,
                                        ok: String(localized: "Delete"), destructive: true, window: window) else { return }
            do {
                try await withPassword(title: String(localized: "Deleting…")) { pw, c in
                    try await self.engine.delete(items: sel.map(\.path), from: self.archiveURL,
                                                 context: UpdateContext(password: pw, encryptHeaders: self.headersEncrypted), job: c.job)
                }
                await load()
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot delete"), window: window)
            }
        }
    }

    func renameSelection() {
        guard canModify, let node = selectedNodes.first, selectedNodes.count == 1 else { return }
        Task {
            guard let newName = await Prompts.text(String(localized: "Rename “\(node.name)” to:"), initial: node.name, ok: String(localized: "Rename"), window: window),
                  newName != node.name else { return }
            guard !newName.contains("/") else {
                Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "The name cannot contain “/”.")), window: window)
                return
            }
            let parent = node.parent?.path ?? ""
            let newPath = parent.isEmpty ? newName : parent + "/" + newName
            do {
                try await withPassword(title: String(localized: "Renaming…")) { pw, c in
                    try await self.engine.rename(item: node.path, to: newPath, in: self.archiveURL,
                                                 context: UpdateContext(password: pw, encryptHeaders: self.headersEncrypted), job: c.job)
                }
                await load()
                selection = [newPath]
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot rename"), window: window)
            }
        }
    }

    func createFolder() {
        guard canAddFiles else { return }
        Task {
            guard let name = await Prompts.text(String(localized: "New folder name:"), initial: String(localized: "New Folder"), ok: String(localized: "Create"), window: window) else { return }
            let path = currentPath.isEmpty ? name : currentPath + "/" + name
            do {
                try await withPassword(title: String(localized: "Creating folder…")) { pw, c in
                    try await self.engine.createFolder(named: path, in: self.archiveURL,
                                                       context: UpdateContext(password: pw, encryptHeaders: self.headersEncrypted), job: c.job)
                }
                await load()
                selection = [path]
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot create folder"), window: window)
            }
        }
    }

    func chooseFilesToAdd() {
        guard canAddFiles, let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose files to add to “\(currentPath.isEmpty ? archiveName : currentPath)”")
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK else { return }
            self.addFiles(panel.urls, confirm: false)
        }
    }

    /// Adds files into the current folder (drag & drop / Add button).
    func addFiles(_ urls: [URL], confirm: Bool = true) {
        guard canAddFiles, !urls.isEmpty else { return }
        Task {
            if confirm {
                let target = currentPath.isEmpty ? archiveName : currentPath
                let question = urls.count == 1 ? String(localized: "Add “\(urls[0].lastPathComponent)” to “\(target)”?")
                                               : String(localized: "Add \(urls.count) items to “\(target)”?")
                guard await Prompts.confirm(question, ok: String(localized: "Add"), window: window) else { return }
            }
            var options = AddOptions(format: ArchiveFormat(rawValue: (listing?.type ?? "7z").lowercased()) ?? .sevenZip)
            options.level = 5
            let folder = currentPath
            do {
                try await withPassword(title: String(localized: "Adding to \(archiveName)…")) { pw, c in
                    var o = options
                    if let pw {
                        o.password = pw
                        o.encryptFileNames = self.headersEncrypted
                    }
                    return try await self.engine.add(files: urls, to: self.archiveURL, options: o, intoFolder: folder, job: c.job)
                }
                await load()
                selection = Set(urls.map { folder.isEmpty ? $0.lastPathComponent : folder + "/" + $0.lastPathComponent })
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot add files"), window: window)
            }
        }
    }

    /// Used by drag-out file promises: extracts `node` into `folder`.
    func extractForDrag(_ node: ArchiveNode, into folder: URL) async throws {
        let base = node.parent?.path ?? ""
        try await withPassword(title: String(localized: "Copying \(node.name)…")) { pw, c in
            try await self.engine.extractRelative(archive: self.archiveURL, items: self.itemArgs([node]), baseFolder: base, to: folder,
                                                  overwrite: .renameExtracted, password: pw, job: c.job)
        }
    }

    // MARK: Checksums

    /// Extracts the selection (or the current folder's items) to a temp folder and
    /// shows its checksums, named as in the archive's current folder.
    func calculateChecksum(method: String) {
        let nodes = selectedNodes.isEmpty ? items : selectedNodes
        guard !nodes.isEmpty else { return }
        let folder = currentPath
        Task {
            guard let (root, _) = await extractToTemp(nodes, title: String(localized: "Preparing files…")) else { return }
            let base = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
            let files = nodes.map { base.appendingPathComponent($0.name) }
            await QuickActions.showChecksums(files, method: method, engine: engine, parent: window, sourceName: archiveName)
        }
    }

    // MARK: Quick Look support

    @Published private(set) var quickLookURLs: [URL] = []

    func prepareQuickLook() async -> [URL] {
        let files = selectedNodes.filter { !$0.isDirectory }
        guard !files.isEmpty else { return [] }
        guard let (_, urls) = await extractToTemp(files, title: String(localized: "Preparing preview…")) else { return [] }
        quickLookURLs = urls
        return urls
    }

    // MARK: Cleanup

    func cleanup() {
        watchTimer?.invalidate()
        watchTimer = nil
        let fm = FileManager.default
        // Keep temp copies that are still open in other apps for edited files; remove the rest.
        let watchedRoots = Set(watched.map(\.root))
        for d in tempDirectories where !watchedRoots.contains(d) {
            try? fm.removeItem(at: d)
        }
        tempDirectories.removeAll()
    }

    // MARK: Info

    func infoRows() -> [(String, [KeyValue])] {
        var sections: [(String, [KeyValue])] = []
        if let listing {
            var props = listing.archiveProperties.filter { !$0.value.isEmpty }
            let root = listing.root
            props.append(KeyValue(String(localized: "Folders"), "\(root.folderCount)"))
            props.append(KeyValue(String(localized: "Files"), "\(root.fileCount)"))
            props.append(KeyValue(String(localized: "Total size"), "\(SizeFormat.human(root.size)) (\(root.size) bytes)"))
            props.append(KeyValue(String(localized: "Packed size"), "\(SizeFormat.human(root.packedSize)) (\(root.packedSize) bytes)"))
            if headersEncrypted { props.append(KeyValue(String(localized: "Encrypted names"), "+")) }
            sections.append((String(localized: "Archive"), props))
        }
        for node in selectedNodes.prefix(10) {
            var props = node.entry?.properties.filter { !$0.value.isEmpty } ?? [KeyValue(String(localized: "Path"), node.path)]
            if node.isDirectory {
                props.append(KeyValue(String(localized: "Folders"), "\(node.folderCount)"))
                props.append(KeyValue(String(localized: "Files"), "\(node.fileCount)"))
                props.append(KeyValue(String(localized: "Total size"), "\(SizeFormat.human(node.size)) (\(node.size) bytes)"))
            }
            sections.append((node.name, props))
        }
        return sections
    }
}
