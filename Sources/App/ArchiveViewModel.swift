// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SevenZipKit

enum SortKey: String {
    case name, size, packedSize, modified, crc, encrypted, method, attributes, block, folders, files, type, unsorted
}

/// A file extracted to a temp folder and opened in another app; changes are
/// offered back to the archive.
struct WatchedFile {
    /// The archive (outer file or a nested temp copy) the file belongs to.
    var archiveURL: URL
    let archivePath: String
    let root: URL
    let fileURL: URL
    var modified: Date?
    /// Changed in the editor but not written to the archive (the user said no).
    var notWrittenBack = false
}

/// How expensive it is to update an archive in place.
enum UpdateCost: Int, Comparable {
    /// zip, tar, wim, non-solid 7z: 7-Zip rewrites just the changed items.
    case easy
    /// Solid 7z, compressed tar (gz/xz/bz2/zst) and other single-stream formats:
    /// the whole archive is recompressed.
    case fullRepack

    static func < (a: UpdateCost, b: UpdateCost) -> Bool { a.rawValue < b.rawValue }

    static func of(_ listing: ArchiveListing?) -> UpdateCost {
        guard let listing, let type = listing.type?.lowercased() else { return .fullRepack }
        if listing.isSingleStream { return .fullRepack }
        switch type {
        case "zip", "tar", "wim": return .easy
        case "7z": return listing.property("Solid") == "+" ? .fullRepack : .easy
        default: return .fullRepack
        }
    }

    /// Settings › Advanced: update without asking.
    @MainActor var autoUpdate: Bool {
        get { self == .easy ? AppSettings.autoUpdateEasy : AppSettings.autoUpdateFullRepack }
        nonmutating set {
            if self == .easy { AppSettings.autoUpdateEasy = newValue } else { AppSettings.autoUpdateFullRepack = newValue }
        }
    }
}

/// An archive level the user entered a nested archive from (Windows 7-Zip
/// opens archives inside archives in the same window, like folders).
struct ArchiveLevel {
    var archiveURL: URL
    var listing: ArchiveListing?
    var password: String?
    var headersEncrypted: Bool
    var archiveIsWritable: Bool
    var lastDiskModification: Date?
    /// Folder that was shown, and the nested archive's path inside it.
    var folderPath: String
    var nestedItemPath: String
}

/// The archive currently shown when it is nested: where its temp copy lives.
struct NestedInfo {
    /// Path of the nested archive inside its parent archive.
    let pathInParent: String
    /// Temp folder holding the copy at `<root>/<pathInParent>`.
    let root: URL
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
    /// The archive shown now: the document's file, or a temp copy of a nested archive.
    private(set) var archiveURL: URL
    /// The document's own archive (outermost level).
    private(set) var rootArchiveURL: URL
    let engine: SevenZipEngine
    weak var document: ArchiveDocument?
    weak var window: NSWindow?

    @Published private(set) var listing: ArchiveListing?
    @Published private(set) var currentFolder: ArchiveNode?
    @Published private(set) var items: [ArchiveNode] = []
    @Published var selection: Set<String> = []
    /// The item the user selected last (the list's focused row).
    var focusedPath: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isBusy = false
    @Published private(set) var loadError: String?
    // View state shared by all archive windows and remembered between launches.
    @Published var sortKey: SortKey = SortKey(rawValue: UserDefaults.standard.string(forKey: "ListSortKey") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(sortKey.rawValue, forKey: "ListSortKey"); resort() }
    }
    @Published var sortAscending = UserDefaults.standard.object(forKey: "ListSortAscending") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sortAscending, forKey: "ListSortAscending"); resort() }
    }
    @Published var extractRequest: ExtractRequest?
    @Published var showInfo = false
    @Published var filterText = "" { didSet { resort() } }
    /// View › Flat View: all files below the current folder in one list.
    @Published var flatView = UserDefaults.standard.bool(forKey: "ListFlatView") {
        didSet { UserDefaults.standard.set(flatView, forKey: "ListFlatView"); resort() }
    }
    /// Go › Back / Forward (this window), as in Finder.
    @Published private(set) var backList: [Location] = []
    @Published private(set) var forwardList: [Location] = []
    private var lastLocation: Location?
    private var isHistoryNavigation = false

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
    /// Parent levels, outermost first; empty when the document's archive is shown.
    @Published private(set) var parents: [ArchiveLevel] = []
    private(set) var nested: NestedInfo?
    /// Nested temp copies (paths) that were modified and not yet written back to their parent.
    @Published private var modifiedNested: Set<String> = []

    /// Some nested level shown in this window has changes not written to its parent.
    var hasPendingNestedChanges: Bool { isNested && !modifiedNested.isEmpty }

    init(archiveURL: URL, engine: SevenZipEngine) {
        self.archiveURL = archiveURL
        self.rootArchiveURL = archiveURL
        self.engine = engine
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkWatchedFiles() }
        }
    }

    deinit {
        if let o = activationObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The document's archive was renamed or moved (in Finder): follow it.
    func archiveMoved(to newURL: URL) {
        let old = rootArchiveURL
        guard newURL.standardizedFileURL != old.standardizedFileURL else { return }
        rootArchiveURL = newURL
        if isNested { parents[0].archiveURL = newURL } else { archiveURL = newURL }
        if let type = SevenZipEngine.openType(for: old) {
            SevenZipEngine.setOpenType(type, for: newURL)
            SevenZipEngine.setOpenType(nil, for: old)
        }
        for i in watched.indices where watched[i].archiveURL == old { watched[i].archiveURL = newURL }
        if staleLevels.remove(old) != nil { staleLevels.insert(newURL) }
        if let f = currentFolder { window?.title = title(for: f) }
    }

    // MARK: Derived state

    var archiveName: String { archiveURL.lastPathComponent }
    var currentPath: String { currentFolder?.path ?? "" }

    var isNested: Bool { nested != nil }

    /// Where extraction defaults are computed from: the archive file itself, or
    /// for a nested archive a file of its name next to the document's archive.
    var extractBaseURL: URL {
        isNested ? rootArchiveURL.deletingLastPathComponent().appendingPathComponent(archiveName) : archiveURL
    }

    /// Whether this archive's nested temp copy has changes not yet written to its parent.
    var hasUnsavedNestedChanges: Bool {
        isNested && modifiedNested.contains(archiveURL.standardizedFileURL.path)
    }

    /// After a change to the shown archive: if it is nested, write it into its
    /// parent and so on up to the document's archive, right away.
    func markModified() async {
        guard isNested else { return }
        modifiedNested.insert(archiveURL.standardizedFileURL.path)
        await writeChain(from: parents.count)
    }

    /// One level of the chain root (0) … shown archive (parents.count).
    private struct LevelRef {
        let url: URL
        let listing: ArchiveListing?
        let password: String?
        let headersEncrypted: Bool
        /// Path of this archive inside the level above (nil for the document's archive).
        let pathInParent: String?
    }

    private var levels: [LevelRef] {
        var r: [LevelRef] = []
        for (k, p) in parents.enumerated() {
            r.append(LevelRef(url: p.archiveURL, listing: p.listing, password: p.password,
                              headersEncrypted: p.headersEncrypted,
                              pathInParent: k == 0 ? nil : parents[k - 1].nestedItemPath))
        }
        r.append(LevelRef(url: archiveURL, listing: listing, password: password, headersEncrypted: headersEncrypted,
                          pathInParent: parents.last?.nestedItemPath))
        return r
    }

    /// Parent levels whose cached listing is out of date (reloaded when shown again).
    private var staleLevels: Set<URL> = []

    /// Writes level `k`'s archive into its parent, that one into its parent, … up
    /// to the document's archive. On failure the remaining levels are left marked
    /// as modified, so leaving them asks again.
    @discardableResult
    private func writeChain(from k: Int) async -> Bool {
        let chain = levels
        guard k > 0, k < chain.count else { return true }
        for j in stride(from: k, to: 0, by: -1) {
            let child = chain[j], parent = chain[j - 1]
            guard let path = child.pathInParent else { break }
            let rawPath = parent.listing?.node(at: path)?.archivePath
            do {
                try await withPassword(title: String(localized: "Updating \(parent.url.lastPathComponent)…")) { _, c in
                    try await self.engine.replaceItem(at: path, archivePath: rawPath, in: parent.url, with: child.url,
                                                      context: UpdateContext(password: parent.password,
                                                                             encryptHeaders: parent.headersEncrypted,
                                                                             zipEncryption: parent.listing?.zipEncryption),
                                                      job: c.job)
                }
                modifiedNested.remove(child.url.standardizedFileURL.path)
                staleLevels.insert(parent.url)
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot update the archive"), window: window)
                return false
            }
        }
        return true
    }

    /// The costliest update in the chain from level `k` up to the document's archive.
    private func updateCost(fromLevel k: Int) -> UpdateCost {
        levels.prefix(k + 1).map { UpdateCost.of($0.listing) }.max() ?? .fullRepack
    }

    var isMultiVolume: Bool {
        archiveURL.pathExtension == "001" || (listing?.property("Volumes").map { $0 != "1" } ?? false)
    }

    var canModify: Bool { listing != nil && readOnlyReason == nil }

    /// Why the shown archive can't be modified (the "Read-only" label's tooltip), or nil.
    var readOnlyReason: String? {
        guard let listing else { return nil }
        if !listing.isUpdatable { return String(localized: "7-Zip cannot modify archives of this type.") }
        if isMultiVolume { return String(localized: "Multi-volume archives can't be modified.") }
        // Opened as a forced type (Open archive › *, #, …): view only.
        if SevenZipEngine.openType(for: archiveURL) != nil {
            return String(localized: "The archive was opened as a chosen type, so it can only be viewed.")
        }
        if !archiveIsWritable { return String(localized: "You don't have permission to modify this file.") }
        return nil
    }

    /// Single-stream formats (gz, bz2, xz) hold exactly one item, which can't be deleted.
    var canDelete: Bool { canModify && listing?.isSingleStream != true }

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
        listing?.isSingleStream == true ? [] : nodes.map(\.archivePath)
    }

    func updateContext(password: String?) -> UpdateContext {
        UpdateContext(password: password, encryptHeaders: headersEncrypted, zipEncryption: listing?.zipEncryption)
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

    func load(resetFolder: Bool = false) async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        let previousPath = resetFolder ? "" : currentPath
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
                loadError = SevenZipError.readable(listing.warnings.joined(separator: "\n"))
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
                         kind: OperationKind = .other, totals: ProgressTotals = ProgressTotals(),
                         _ body: @escaping (String?, OperationController) async throws -> T,
                         passwordEntered: ((String) -> Void)? = nil) async throws -> T {
        isBusy = true
        defer { isBusy = false }
        return try await OperationController.run(title: title, parent: window, kind: kind,
                                                 path: rootArchiveURL.path, totals: totals) { c in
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
                    let onCommandLine = self.engine.passesPasswordOnCommandLine(self.archiveURL)
                    guard let newPw = await c.askPassword(onCommandLine: onCommandLine) else { throw SevenZipError.cancelled }
                    pw = newPw
                }
            }
        }
    }

    // MARK: Navigation

    func setFolder(_ folder: ArchiveNode, keepSelection: Bool = false) {
        let changed = folder.path != currentFolder?.path
        currentFolder = folder
        noteLocation()
        if changed || !keepSelection { selection = [] }
        resort()
        if !keepSelection, let w = window { w.title = title(for: folder) }
        window?.title = title(for: folder)
        let existing = Set(items.map(\.path))
        selection = selection.intersection(existing)
    }

    private func title(for folder: ArchiveNode) -> String {
        windowTitle(displayName: rootArchiveURL.lastPathComponent, folder: folder)
    }

    /// "outer.7z › inner.zip — folder/sub".
    func windowTitle(displayName: String, folder: ArchiveNode? = nil) -> String {
        let names = [displayName] + parents.dropFirst().map(\.archiveURL.lastPathComponent)
            + (isNested ? [archiveName] : [])
        var title = names.joined(separator: " › ")
        let path = (folder ?? currentFolder)?.path ?? ""
        if !path.isEmpty { title += " — " + path }
        return title
    }

    func goUp() {
        guard let parent = currentFolder?.parent else {
            if isNested { Task { await leaveNested() } }
            return
        }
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
        var list = flatView ? folder.descendants().filter { !$0.isDirectory } : folder.children
        let f = filterText.trimmingCharacters(in: .whitespaces)
        if !f.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(f) } }
        let asc = sortAscending
        if sortKey == .unsorted { items = list; return }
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
            case .attributes: r = (a.entry?.attributes ?? "").compare(b.entry?.attributes ?? "")
            case .block: r = Self.cmp(Int(a.entry?.block ?? "") ?? -1, Int(b.entry?.block ?? "") ?? -1)
            case .folders: r = Self.cmp(a.folderCount, b.folderCount)
            case .files: r = Self.cmp(a.fileCount, b.fileCount)
            case .type: r = (a.name as NSString).pathExtension.localizedCaseInsensitiveCompare((b.name as NSString).pathExtension)
            case .unsorted: return false
            }
            if r == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return asc ? r == .orderedAscending : r == .orderedDescending
        }
        items = list
    }

    private static func cmp<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    /// Name shown in the list: in Flat View, the path below the current folder.
    func displayName(_ node: ArchiveNode) -> String {
        guard flatView, let base = currentFolder?.path else { return node.name }
        return Self.relativePath(node, in: base)
    }

    /// `node`'s path below the archive folder `folder` (its name for a direct child;
    /// in Flat View items can be deeper).
    static func relativePath(_ node: ArchiveNode, in folder: String) -> String {
        guard !folder.isEmpty else { return node.path }
        return node.path.hasPrefix(folder + "/") ? String(node.path.dropFirst(folder.count + 1)) : node.name
    }

    // MARK: Back / Forward

    /// A folder in this window: the nested archives entered (item paths,
    /// outermost first) and the folder inside the innermost one.
    struct Location: Equatable {
        let chain: [String]
        let path: String
    }

    /// Item paths of the nested archives entered, outermost first.
    var nestedChain: [String] { parents.map(\.nestedItemPath) }

    private func noteLocation() {
        guard let f = currentFolder else { return }
        let loc = Location(chain: nestedChain, path: f.path)
        guard loc != lastLocation else { return }
        if let last = lastLocation, !isHistoryNavigation {
            backList.append(last)
            if backList.count > 100 { backList.removeFirst() }
            forwardList = []
        }
        lastLocation = loc
    }

    var canGoBack: Bool { !backList.isEmpty }
    var canGoForward: Bool { !forwardList.isEmpty }

    func goBack() {
        guard let target = backList.popLast(), let here = lastLocation else { return }
        Task {
            if await go(to: target) { forwardList.append(here) } else { backList.append(target) }
        }
    }

    func goForward() {
        guard let target = forwardList.popLast(), let here = lastLocation else { return }
        Task {
            if await go(to: target) { backList.append(here) } else { forwardList.append(target) }
        }
    }

    /// Leaves or enters nested archives as needed, then shows the folder.
    private func go(to target: Location) async -> Bool {
        isHistoryNavigation = true
        defer { isHistoryNavigation = false }
        let chain = nestedChain
        var common = 0
        while common < min(chain.count, target.chain.count), chain[common] == target.chain[common] { common += 1 }
        guard await leaveNested(toDepth: common, allowCancel: true) else { return false }
        for p in target.chain.dropFirst(common) {
            guard let node = listing?.node(at: p) else { return false }
            await enterNested(node)
            guard nestedChain.last == p else { return false }
        }
        if let node = listing?.node(at: target.path) { setFolder(node) }
        return true
    }

    // MARK: Opening items

    static var archiveExtensions: Set<String> { FinderMenuSettings.archiveExtensions }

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
        if sel.count == 1 { open(sel[0]) } else { sel.filter { !$0.isDirectory }.forEach { openOutside($0) } }
    }

    /// Extracts to a temp folder and opens the copy in this window as an archive;
    /// `type` forces the format ("*" = any handler, "#" = parser), like Open Inside * / #.
    func openInside(_ node: ArchiveNode, type: String? = nil) {
        guard !node.isDirectory || type != nil else { setFolder(node); return }
        Task { await enterNested(node, type: type) }
    }

    // MARK: Nested archives (same window, like Windows 7-Zip)

    /// Extracts `node` to a temp folder and shows it as an archive in this window.
    func enterNested(_ node: ArchiveNode, type: String? = nil) async {
        guard let (root, urls) = await extractToTemp([node]), let url = urls.first else { return }
        SevenZipEngine.setOpenType(type, for: url)
        let saved = ArchiveLevel(archiveURL: archiveURL, listing: listing, password: password,
                                 headersEncrypted: headersEncrypted, archiveIsWritable: archiveIsWritable,
                                 lastDiskModification: lastDiskModification, folderPath: currentPath,
                                 nestedItemPath: node.path)
        let savedNested = nested
        parents.append(saved)
        // A level pushes its own NestedInfo; keep the parent's so it can be restored.
        nestedStack.append(savedNested)
        nested = NestedInfo(pathInParent: node.path, root: root)
        archiveURL = url
        password = nil
        headersEncrypted = false
        listing = nil
        currentFolder = nil
        items = []
        selection = []
        await load(resetFolder: true)
        if listing == nil {
            // Not an archive (or no password): go back to the parent level.
            let message = loadError ?? ""
            await popLevel(writeBack: false)
            Prompts.showError(SevenZipError.cannotOpenArchive(message),
                              title: String(localized: "Cannot open \(node.name) as an archive"), window: window)
        }
    }

    private var nestedStack: [NestedInfo?] = []
    #if DEBUG
    /// Self-test: answer the write-back prompt without showing it.
    static var debugAutoWriteBack: Bool?
    #endif

    /// Leaves the nested archive shown now. If it was modified, asks whether to
    /// write it back into its parent archive. Returns false if canceled.
    @discardableResult
    func leaveNested(allowCancel: Bool = false) async -> Bool {
        guard isNested, let parent = parents.last else { return true }
        await checkWatchedFilesBeforeLeaving()
        var writeBack = false
        #if DEBUG
        if let auto = Self.debugAutoWriteBack {
            return await popLevel(writeBack: auto && hasUnsavedNestedChanges)
        }
        #endif
        if hasUnsavedNestedChanges {
            let alert = NSAlert()
            alert.messageText = String(localized: "Update “\(archiveName)” in “\(parent.archiveURL.lastPathComponent)”?")
            alert.informativeText = String(localized: "The archive “\(archiveName)” was modified. Do you want to write the changes back into “\(parent.archiveURL.lastPathComponent)”?")
            alert.addButton(withTitle: String(localized: "Update"))
            alert.addButton(withTitle: String(localized: "Don't Update"))
            if allowCancel { alert.addButton(withTitle: String(localized: "Cancel")) }
            let r = await Prompts.present(alert, window: window)
            if r == .alertThirdButtonReturn { return false }
            writeBack = r == .alertFirstButtonReturn
        }
        return await popLevel(writeBack: writeBack)
    }

    /// Leaves nested levels until `depth` parents remain (0 = the document's archive).
    @discardableResult
    func leaveNested(toDepth depth: Int, allowCancel: Bool = false) async -> Bool {
        while parents.count > depth {
            guard await leaveNested(allowCancel: allowCancel) else { return false }
        }
        return true
    }

    @discardableResult
    private func popLevel(writeBack: Bool) async -> Bool {
        guard let parent = parents.last, let info = nested else { return true }
        let nestedURL = archiveURL
        var wroteBack = false
        if writeBack {
            let rawPath = parent.listing?.node(at: info.pathInParent)?.archivePath
            do {
                try await withPassword(title: String(localized: "Updating \(parent.archiveURL.lastPathComponent)…")) { _, c in
                    try await self.engine.replaceItem(at: info.pathInParent, archivePath: rawPath, in: parent.archiveURL, with: nestedURL,
                                                      context: UpdateContext(password: parent.password,
                                                                             encryptHeaders: parent.headersEncrypted,
                                                                             zipEncryption: parent.listing?.zipEncryption),
                                                      job: c.job)
                }
                wroteBack = true
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot update the archive"), window: window)
                return false
            }
        }
        modifiedNested.remove(nestedURL.standardizedFileURL.path)
        watched.removeAll { $0.archiveURL == nestedURL }
        parents.removeLast()
        nested = nestedStack.popLast() ?? nil
        archiveURL = parent.archiveURL
        password = parent.password
        headersEncrypted = parent.headersEncrypted
        archiveIsWritable = parent.archiveIsWritable
        lastDiskModification = parent.lastDiskModification
        if wroteBack || staleLevels.contains(parent.archiveURL) {
            staleLevels.remove(parent.archiveURL)
            if wroteBack { await markModified() }
            listing = parent.listing
            if let l = parent.listing, let f = l.node(at: parent.folderPath) { setFolder(f) }
            await load()
        } else if let l = parent.listing {
            listing = l
            setFolder(l.node(at: parent.folderPath) ?? l.root)
        }
        selection = [parent.nestedItemPath]
        if let f = currentFolder { window?.title = title(for: f) }
        return true
    }

    /// Before leaving a nested level: offer updates for edited files of it.
    private func checkWatchedFilesBeforeLeaving() async {
        let mine = watched.indices.filter { watched[$0].archiveURL == archiveURL }
        for i in mine {
            let w = watched[i]
            let mod = (try? FileManager.default.attributesOfItem(atPath: w.fileURL.path)[.modificationDate]) as? Date
            guard let mod, mod != w.modified else { continue }
            watched[i].modified = mod
            await offerUpdate(w)
        }
    }

    /// Breadcrumbs across levels: archive names and their folders.
    struct Crumb: Hashable {
        let title: String
        let isArchive: Bool
        /// Number of parent levels that stay when this crumb is clicked.
        let depth: Int
        let path: String
    }

    var crumbs: [Crumb] {
        var result: [Crumb] = []
        for (depth, level) in parents.enumerated() {
            result.append(Crumb(title: level.archiveURL.lastPathComponent, isArchive: true, depth: depth, path: ""))
            if let l = level.listing, let node = l.node(at: level.folderPath) {
                for c in node.pathComponents {
                    result.append(Crumb(title: c.name, isArchive: false, depth: depth, path: c.path))
                }
            }
        }
        // Nested levels show the name of the item in the parent (not the temp path).
        let depth = parents.count
        let name = depth == 0 ? archiveName : (parents.last.map { ($0.nestedItemPath as NSString).lastPathComponent } ?? archiveName)
        result.append(Crumb(title: name, isArchive: true, depth: depth, path: ""))
        for c in currentFolder?.pathComponents ?? [] {
            result.append(Crumb(title: c.name, isArchive: false, depth: depth, path: c.path))
        }
        return result
    }

    func open(crumb: Crumb) {
        if crumb.depth == parents.count {
            navigate(toPath: crumb.path)
            return
        }
        Task {
            guard await leaveNested(toDepth: crumb.depth) else { return }
            navigate(toPath: crumb.path)
        }
    }

    /// Extracts to a temp folder and opens with the default app (or `app`, from
    /// Open With); watches for edits to offer them back to the archive.
    func openOutside(_ node: ArchiveNode, app: URL? = nil) {
        guard !node.isDirectory else { return }
        Task {
            guard let (root, urls) = await extractToTemp([node]), let url = urls.first else { return }
            let mod = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            if canModify {
                watched.append(WatchedFile(archiveURL: archiveURL, archivePath: node.path, root: root,
                                           fileURL: url, modified: mod))
                startWatchTimer()
            }
            let openWith = { (app: URL) in
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                    if let error { Task { @MainActor in Prompts.showError(error, title: String(localized: "Cannot open \(node.name)"), window: self.window) } }
                }
            }
            if let app {
                openWith(app)
            } else if !NSWorkspace.shared.open(url) {
                // No default application: let the user pick one.
                OpenWithMenu.chooseApplication(window: window) { openWith($0) }
            }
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
            let urls = nodes.map { root.appendingPathComponent($0.path) }
            Quarantine.propagate(from: rootArchiveURL, to: urls)
            return (root, urls)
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
                await offerUpdate(w)
                self.askingAboutWatched = false
                self.checkWatchedFiles()
            }
            return
        }
    }

    /// Right after the editor saves: "File was modified. Update it in the archive?"
    /// (or silently, per Settings › Advanced). For a file from a nested archive one
    /// answer updates the whole chain: file → nested archive → … → document's archive.
    private func offerUpdate(_ w: WatchedFile, ask: Bool = true) async {
        guard let k = levels.firstIndex(where: { $0.url == w.archiveURL }) else { return }
        let cost = updateCost(fromLevel: k)
        if ask && !cost.autoUpdate {
            let alert = NSAlert()
            alert.messageText = String(localized: "File “\(w.fileURL.lastPathComponent)” was modified.")
            let target = k == 0 ? w.archiveURL.lastPathComponent : rootArchiveURL.lastPathComponent
            alert.informativeText = cost == .fullRepack
                ? String(localized: "Do you want to update it in the archive “\(target)”? The whole archive has to be recompressed, which can take a while.")
                : String(localized: "Do you want to update it in the archive “\(target)”?")
            alert.addButton(withTitle: String(localized: "Update"))
            alert.addButton(withTitle: String(localized: "Don't Update"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Update automatically without asking")
            let answer = await Prompts.present(alert, window: window)
            if alert.suppressionButton?.state == .on, answer == .alertFirstButtonReturn { cost.autoUpdate = true }
            guard answer == .alertFirstButtonReturn else {
                setNotWrittenBack(w, true)
                return
            }
        }
        let level = levels[k]
        let rawPath = level.listing?.node(at: w.archivePath)?.archivePath ?? w.archivePath
        do {
            try await withPassword(title: String(localized: "Updating \(w.archiveURL.lastPathComponent)…")) { _, c in
                try await self.engine.update(archive: w.archiveURL, root: w.root, relativePaths: [w.archivePath],
                                             archivePaths: [rawPath], context: UpdateContext(password: level.password,
                                                                    encryptHeaders: level.headersEncrypted,
                                                                    zipEncryption: level.listing?.zipEncryption), job: c.job)
            }
            setNotWrittenBack(w, false)
            if k > 0 { modifiedNested.insert(w.archiveURL.standardizedFileURL.path) }
            await writeChain(from: k)
            if k == parents.count { await load() } else { staleLevels.insert(w.archiveURL) }
        } catch {
            setNotWrittenBack(w, true)
            Prompts.showError(error, title: String(localized: "Cannot update the archive"), window: window)
        }
    }

    private func setNotWrittenBack(_ w: WatchedFile, _ value: Bool) {
        if let i = watched.firstIndex(where: { $0.fileURL == w.fileURL }) { watched[i].notWrittenBack = value }
    }

    /// Edited temp files whose changes are not in the archive (declined, or saved
    /// since the last check).
    var unsavedEditedFiles: [WatchedFile] {
        watched.filter { w in
            let mod = (try? FileManager.default.attributesOfItem(atPath: w.fileURL.path)[.modificationDate]) as? Date
            return w.notWrittenBack || (mod != nil && mod != w.modified)
        }
    }

    /// Before closing the window or quitting: warn about edited files that were not
    /// written back. Returns false to cancel closing.
    func confirmCloseWithEditedFiles() async -> Bool {
        let files = unsavedEditedFiles
        guard !files.isEmpty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Some edited files were not saved to “\(rootArchiveURL.lastPathComponent)”.")
        alert.informativeText = files.map(\.fileURL.lastPathComponent).joined(separator: "\n")
        alert.addButton(withTitle: String(localized: "Update Archive"))
        alert.addButton(withTitle: String(localized: "Discard Changes"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let r = await Prompts.present(alert, window: window)
        if r == .alertThirdButtonReturn { return false }
        if r == .alertFirstButtonReturn {
            for w in files {
                if let i = watched.firstIndex(where: { $0.fileURL == w.fileURL }) {
                    watched[i].modified = (try? FileManager.default.attributesOfItem(atPath: w.fileURL.path)[.modificationDate]) as? Date
                }
                await offerUpdate(w, ask: false)
            }
            if !unsavedEditedFiles.filter(\.notWrittenBack).isEmpty { return false }
        }
        watched.removeAll()
        return true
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
            let dest = settings.destination
            let all = request.selection.isEmpty
            let fm = FileManager.default
            // Eliminate duplication of root folder: "dest/foo" + archive root "foo/" -> the
            // archive's "foo" becomes "dest" itself. Compared with the folder's own name
            // (the base name, before any " 2" is added below).
            var rootName: String?
            if settings.eliminateDuplicateRoot, settings.pathMode == .fullPaths {
                let candidate: String? = all ? listing?.singleRootFolderName
                    : (request.selection.count == 1 && request.selection[0].isDirectory ? request.selection[0].name : nil)
                if let candidate, candidate == dest.lastPathComponent { rootName = candidate }
            }
            // Extract to "name/" (the proposed folder) when it exists: "name 2" if
            // Settings › Extraction asks for a new folder; otherwise merge (asking per file).
            let proposed = AppSettings.defaultExtractDestination(for: extractBaseURL)
            let toNameFolder = AppSettings.extractLocation != .besideArchive
                && dest.standardizedFileURL.path == proposed.standardizedFileURL.path
            let finalFolder = toNameFolder && AppSettings.extractToFolderUnique ? AppSettings.uniqueURL(dest) : dest
            // Where 7zz extracts to: with a root folder to drop, its parent (or, for a new
            // "name 2", a staging folder whose "foo" is then renamed).
            let staging = rootName != nil && finalFolder != dest
                ? dest.deletingLastPathComponent().appendingPathComponent(".7zm-staging-\(UUID().uuidString)", isDirectory: true) : nil
            let target = staging ?? (rootName != nil ? dest.deletingLastPathComponent() : finalFolder)
            defer { if let staging { try? fm.removeItem(at: staging) } }
            // Top-level items the extraction writes into `target` (for quarantine).
            let names: Set<String>? = settings.pathMode == .noPaths ? []
                : all ? listing.map { Set($0.root.children.map(\.name)) } : Set(request.selection.map(\.name))
            let snapshot = staging == nil ? await Quarantine.snapshot(for: rootArchiveURL, of: target, names: names) : nil
            do {
                let result = try await withPassword(title: String(localized: "Extracting \(archiveName)…"), kind: .extracting,
                                                    totals: .ofNodes(request.selection, listing: listing)) { pw, c in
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
                if let staging, let rootName {
                    try fm.moveItem(at: staging.appendingPathComponent(rootName, isDirectory: true), to: finalFolder)
                    Quarantine.propagateRecursively(from: rootArchiveURL, to: finalFolder)
                } else {
                    await Quarantine.propagate(from: rootArchiveURL, since: snapshot)
                }
                if result.hasWarnings { Self.showWarnings(Self.summary(result), window: window) }
                // Whole archive, no errors or warnings: offer to delete it (#35).
                if all, result.exitCode == 0, !isNested, !isMultiVolume,
                   await DeleteAfterExtraction.offer(archiveURL, window: window) {
                    document?.close()
                }
                if settings.openFolderWhenDone {
                    NSWorkspace.shared.activateFileViewerSelecting([finalFolder])
                }
            } catch {
                Prompts.showError(error, title: String(localized: "Extraction failed"), window: window)
            }
        }
    }

    /// "Completed with warnings" after an extraction that exited with code 1.
    static func showWarnings(_ summary: String, window: NSWindow?) {
        Prompts.showError(SevenZipError.failed(code: 1, message: String(localized: "Completed with warnings:\n") + summary),
                          title: String(localized: "Warnings"), window: window)
    }

    static func summary(_ r: CommandResult) -> String {
        let lines = (r.errorOutput + "\n" + r.output).split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return SevenZipError.readable(lines.filter { $0.contains("WARNING") || $0.contains("ERROR") || $0.hasPrefix("Warnings") }
            .prefix(20).joined(separator: "\n"))
    }

    /// Tests the archive (or the selection). No errors: the "Testing" dialog;
    /// errors: the progress window stays open with the numbered error list.
    func test() {
        let sel = selectedNodes
        Task {
            do {
                try await withPassword(title: String(localized: "Testing \(archiveName)…"), kind: .testing,
                                       totals: .ofNodes(sel, listing: listing)) { pw, c in
                    let r = try await self.engine.testReport(archive: self.archiveURL, items: self.itemArgs(sel),
                                                              password: pw, job: c.job)
                    var shown = r
                    shown.archivePath = self.rootArchiveURL.path
                    if self.isNested { shown.archivePath = self.crumbs.filter(\.isArchive).map(\.title).joined(separator: "/") }
                    if shown.isOK {
                        TestResultWindow.show([shown], parent: self.window)
                    } else {
                        let (lines, count) = TestResultWindow.errorLines([shown])
                        await c.showErrors(lines, count: count)
                    }
                }
            } catch SevenZipError.cancelled {
            } catch {
                Prompts.showError(error, title: String(localized: "Test failed"), window: window)
            }
        }
    }

    func deleteSelection() {
        let sel = selectedNodes
        guard canDelete, !sel.isEmpty else { return }
        Task {
            // Windows 7-Zip: "Confirm File Delete" / "Are you sure you want to delete '<name>'?"
            let question = sel.count == 1 ? String(localized: "Are you sure you want to delete '\(sel[0].name)'?")
                                          : String(localized: "Are you sure you want to delete these \(sel.count) items?")
            guard await Prompts.confirm(String(localized: "Confirm File Delete"), info: question,
                                        ok: String(localized: "Delete"), destructive: true, window: window) else { return }
            do {
                try await withPassword(title: String(localized: "Deleting…")) { pw, c in
                    try await self.engine.delete(items: sel.map(\.archivePath), from: self.archiveURL,
                                                 context: self.updateContext(password: pw), job: c.job)
                }
                await markModified()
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
            if let problem = nameProblem(newName, in: node.parent, except: node) {
                Prompts.showError(SevenZipError.failed(code: 0, message: problem), window: window)
                return
            }
            let parent = node.parent?.path ?? ""
            let newPath = parent.isEmpty ? newName : parent + "/" + newName
            // Keep the item's raw form ("./dir/old" -> "./dir/new").
            var raw = node.archivePath
            while raw.count > 1, raw.hasSuffix("/") { raw.removeLast() }
            let slash = raw.lastIndex(where: { $0 == "/" || $0 == "\\" })
            let newRaw = slash.map { String(raw[...$0]) + newName } ?? newName
            do {
                try await withPassword(title: String(localized: "Renaming…")) { pw, c in
                    try await self.engine.rename(item: raw, to: newRaw, in: self.archiveURL,
                                                 context: self.updateContext(password: pw), job: c.job)
                }
                await markModified()
                await load()
                selection = [newPath]
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot rename"), window: window)
            }
        }
    }

    /// Why `name` can't be used in `folder` (as Finder: "/" or a name taken,
    /// ignoring case), or nil. `except` is the item being renamed.
    func nameProblem(_ name: String, in folder: ArchiveNode?, except: ArchiveNode? = nil) -> String? {
        if name.contains("/") { return String(localized: "The name cannot contain “/”.") }
        let taken = folder?.children.contains { $0 !== except && $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? false
        return taken ? String(localized: "The name “\(name)” is already taken. Please choose a different name.") : nil
    }

    func createFolder() {
        guard canAddFiles else { return }
        Task {
            guard let name = await Prompts.text(String(localized: "New folder name:"), initial: String(localized: "New Folder"), ok: String(localized: "Create"), window: window) else { return }
            if let problem = nameProblem(name, in: currentFolder) {
                Prompts.showError(SevenZipError.failed(code: 0, message: problem), window: window)
                return
            }
            let path = currentPath.isEmpty ? name : currentPath + "/" + name
            do {
                try await withPassword(title: String(localized: "Creating folder…")) { pw, c in
                    try await self.engine.createFolder(named: path, in: self.archiveURL,
                                                       context: self.updateContext(password: pw), job: c.job)
                }
                await markModified()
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

    /// Adds files into the current folder, or into `into` (a folder row they were
    /// dropped on), from drag & drop or the Add button.
    func addFiles(_ urls: [URL], confirm: Bool = true, into: String? = nil) {
        guard canAddFiles, !urls.isEmpty else { return }
        let folder = into ?? currentPath
        Task {
            // Never add an archive to itself (the shown archive or any outer level).
            let own = [rootArchiveURL, archiveURL] + parents.map(\.archiveURL)
            let (urls, skipped) = SelfAdd.split(urls, archives: own)
            guard !urls.isEmpty else {
                SelfAdd.showCannotAdd(window: window)
                return
            }
            if confirm && AppSettings.askBeforeAddingDropped {
                let target = folder.isEmpty ? archiveName : folder
                let alert = NSAlert()
                alert.messageText = urls.count == 1 ? String(localized: "Add “\(urls[0].lastPathComponent)” to “\(target)”?")
                                                    : String(localized: "Add \(urls.count) items to “\(target)”?")
                alert.addButton(withTitle: String(localized: "Add"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = String(localized: "Don't ask again")
                let answer = await Prompts.present(alert, window: window)
                guard answer == .alertFirstButtonReturn else { return }
                if alert.suppressionButton?.state == .on { AppSettings.askBeforeAddingDropped = false }
            }
            defer { if !skipped.isEmpty { SelfAdd.showSkipped(skipped, window: self.window) } }
            // The format's last-used compression settings (as in Add to Archive), minus
            // switches that make no sense when updating an archive.
            var options = AppSettings.lastAddOptions(for: ArchiveFormat(rawValue: (listing?.type ?? "7z").lowercased()) ?? .sevenZip)
            options.password = nil
            options.encryptFileNames = false
            options.volumeSize = nil
            options.deleteAfterCompression = false
            options.updateMode = .addAndReplace
            options.pathMode = .relative
            options.excludedJunk = AppSettings.excludedJunk
            // Keep the zip's encryption (the Add dialog's default is ZipCrypto).
            if let m = listing?.zipEncryption { options.encryptionMethod = m }
            do {
                try await withPassword(title: String(localized: "Adding to \(archiveName)…"), kind: .compressing) { pw, c in
                    let key = try await self.passwordForNewItems(pw, c)
                    var o = options
                    if let key {
                        o.password = key
                        o.encryptFileNames = self.headersEncrypted
                    }
                    let out = self.archiveURL
                    c.setTotals(await Task.detached { ProgressTotals.ofFiles(urls, output: out) }.value)
                    return try await self.engine.add(files: urls, to: self.archiveURL, options: o, intoFolder: folder, job: c.job)
                }
                await markModified()
                await load()
                selection = Set(urls.map { folder.isEmpty ? $0.lastPathComponent : folder + "/" + $0.lastPathComponent })
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot add files"), window: window)
            }
        }
    }

    /// The password new items are encrypted with. An archive with readable names
    /// but encrypted files opens without a password, so it is asked for here and
    /// checked against an encrypted file first; otherwise the added files would be
    /// stored unencrypted. A wrong one throws `.wrongPassword` (asked again).
    private func passwordForNewItems(_ pw: String?, _ c: OperationController) async throws -> String? {
        guard password == nil, let item = listing?.smallestEncryptedFile else { return pw }
        let key: String
        if let pw {
            key = pw
        } else {
            guard let entered = await c.askPassword() else { throw SevenZipError.cancelled }
            key = entered
        }
        guard !key.isEmpty else { throw SevenZipError.wrongPassword("") }
        try await engine.test(archive: archiveURL, items: [item.archivePath], password: key)
        return key
    }

    /// Answer "… to All" given in the replace dialog during the current drag: the
    /// other dragged items use it too. Reset when a new drag starts.
    var dragOverwriteMode: OverwriteMode?
    /// Warnings of the current drag's items, shown once after the last one.
    var dragWarnings: [String] = []
    var dragPending = 0

    /// Used by drag-out file promises: extracts `node` into `folder`. Name conflicts
    /// are handled as in Extract: the overwrite mode last chosen there (by default,
    /// ask with Replace / Skip / Auto Rename and "to All").
    @discardableResult
    func extractForDrag(_ node: ArchiveNode, into folder: URL) async throws -> CommandResult {
        let base = node.parent?.path ?? ""
        let mode = dragOverwriteMode ?? AppSettings.lastOverwriteMode
        let snapshot = await Quarantine.snapshot(for: rootArchiveURL, of: folder, names: [node.name])
        let r = try await withPassword(title: String(localized: "Copying \(node.name)…"), kind: .extracting,
                                       totals: .ofNodes([node], listing: listing)) { pw, c in
            c.onOverwriteAnswer = { [weak self] answer in
                switch answer {
                case .yesToAll: self?.dragOverwriteMode = .overwrite
                case .skipAll: self?.dragOverwriteMode = .skip
                case .autoRenameAll: self?.dragOverwriteMode = .renameExtracted
                default: break
                }
            }
            return try await self.engine.extractRelative(archive: self.archiveURL, items: self.itemArgs([node]), baseFolder: base,
                                                         to: folder, overwrite: mode, password: pw, job: c.job)
        }
        await Quarantine.propagate(from: rootArchiveURL, since: snapshot)
        return r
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
            let files = nodes.map { base.appendingPathComponent(Self.relativePath($0, in: folder)) }
            await QuickActions.showChecksums(files, method: method, engine: engine, parent: window, sourceName: archiveName,
                                             base: base)
        }
    }

    /// Writes a checksum file (.sha256, .sha1, .sha512, .md5) for the selected items
    /// or the current folder; the user picks where (next to the archive by default).
    func writeChecksumFile(extension ext: String) {
        let nodes = selectedNodes.isEmpty ? items : selectedNodes
        guard !nodes.isEmpty, let window else { return }
        let folder = currentPath
        let panel = NSSavePanel()
        let base = nodes.count == 1 ? nodes[0].name : FinderMenuSettings.archiveBaseName(rootArchiveURL)
        panel.nameFieldStringValue = base + "." + ext
        panel.directoryURL = rootArchiveURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let out = panel.url else { return }
            Task { @MainActor in
                if await self.writeChecksumFile(nodes, folder: folder, to: out) {
                    NSWorkspace.shared.activateFileViewerSelecting([out])
                }
            }
        }
    }

    /// Extracts `nodes` (in archive folder `folder`) to a temp folder and writes their checksum file to `out`.
    @discardableResult
    func writeChecksumFile(_ nodes: [ArchiveNode], folder: String, to out: URL) async -> Bool {
        guard let (root, _) = await extractToTemp(nodes, title: String(localized: "Preparing files…")) else { return false }
        let base = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        let files = nodes.map { base.appendingPathComponent(Self.relativePath($0, in: folder)) }
        do {
            try? FileManager.default.removeItem(at: out)
            _ = try await OperationController.run(title: String(localized: "Checksum calculating…"), parent: window) { c in
                try await self.engine.writeChecksumFile(files: files, to: out, base: base, job: c.job)
            }
            return true
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot calculate checksum"), window: window)
            return false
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
