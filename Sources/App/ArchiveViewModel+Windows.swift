import AppKit
import SevenZipKit

/// Commands of Windows 7-Zip's File, Edit and View menus.
extension ArchiveViewModel {
    // MARK: Copy To / Move To (F5 / F6)

    /// Extracts the selection (or the whole folder) into a chosen folder; Move
    /// also deletes it from the archive.
    func copyTo(move: Bool) {
        let nodes = selectedNodes.isEmpty ? items : selectedNodes
        guard !nodes.isEmpty, let window else { return }
        if move && !canModify { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = move ? String(localized: "Move") : String(localized: "Copy")
        panel.message = move ? String(localized: "Move to:") : String(localized: "Copy to:")
        panel.directoryURL = extractBaseURL.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let dest = panel.url else { return }
            Task { await self.copy(nodes, to: dest, move: move) }
        }
    }

    private func copy(_ nodes: [ArchiveNode], to dest: URL, move: Bool) async {
        let base = flatView ? "" : currentPath
        let flat = flatView
        do {
            let r = try await withPassword(title: move ? String(localized: "Moving…") : String(localized: "Copying…")) { pw, c in
                if flat {
                    return try await self.engine.extract(archive: self.archiveURL, items: self.itemArgs(nodes), to: dest,
                                                         pathMode: .noPaths, overwrite: .ask, password: pw, job: c.job)
                }
                return try await self.engine.extractRelative(archive: self.archiveURL, items: self.itemArgs(nodes),
                                                             baseFolder: base, to: dest, overwrite: .ask,
                                                             password: pw, job: c.job)
            }
            Quarantine.propagate(from: rootArchiveURL, result: r, destination: dest, stripPrefix: base)
            if move {
                try await withPassword(title: String(localized: "Deleting…")) { pw, c in
                    try await self.engine.delete(items: nodes.map(\.path), from: self.archiveURL,
                                                 context: UpdateContext(password: pw, encryptHeaders: self.headersEncrypted),
                                                 job: c.job)
                }
                await markModified()
                await load()
            }
        } catch {
            Prompts.showError(error, title: move ? String(localized: "Cannot move") : String(localized: "Cannot copy"), window: window)
        }
    }

    // MARK: View / Edit / Diff (F3 / F4)

    /// View: the viewer program from Settings › Editor, else the default app.
    func viewSelection() {
        selectedNodes.filter { !$0.isDirectory }.forEach { openOutside($0, program: AppSettings.viewerProgram) }
    }

    /// Edit: the editor from Settings › Editor, else TextEdit (7-Zip uses Notepad).
    func editSelection() {
        let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        selectedNodes.filter { !$0.isDirectory }.forEach {
            openOutside($0, program: AppSettings.editorProgram, fallbackApp: textEdit)
        }
    }

    /// Diff: compares two selected files with the diff program (default: opendiff / FileMerge).
    func diffSelection() {
        let files = selectedNodes.filter { !$0.isDirectory }
        guard files.count == 2 else {
            Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "Select two files.")), window: window)
            return
        }
        Task {
            guard let (_, a) = await extractToTemp([files[0]]), let (_, b) = await extractToTemp([files[1]]) else { return }
            var program = AppSettings.diffProgram
            if program.isEmpty {
                program = "/usr/bin/opendiff"
                let hasDeveloperTools = FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools")
                    || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") != nil
                guard hasDeveloperTools else {
                    Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "Choose a Diff program in Settings › Editor.")),
                                      title: String(localized: "Cannot start the Diff program"), window: window)
                    return
                }
            }
            ExternalProgram.open(a + b, program: program, fallbackApp: nil, window: window)
        }
    }

    // MARK: Create File

    func createFile() {
        guard canAddFiles else { return }
        Task {
            guard let name = await Prompts.text(String(localized: "File name:"), initial: String(localized: "New File.txt"),
                                                ok: String(localized: "Create"), window: window), !name.isEmpty else { return }
            guard !name.contains("/") else {
                Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "The name cannot contain “/”.")), window: window)
                return
            }
            let file = AppSettings.makeTempDirectory().appendingPathComponent(name)
            FileManager.default.createFile(atPath: file.path, contents: Data())
            addFiles([file], confirm: false)
        }
    }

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
        guard let ref = selectedNodes.last ?? items.first else { return }
        let ext = (ref.name as NSString).pathExtension.lowercased()
        select(where: { $0.isDirectory == ref.isDirectory && ($0.name as NSString).pathExtension.lowercased() == ext }, add: add)
    }

    // MARK: Comment

    /// Comment…: shows the archive's (or the selected item's) comment. 7-Zip's
    /// command line cannot write comments, so it is read-only here.
    func showComment() {
        let item = selectedNodes.count == 1 ? selectedNodes[0] : nil
        let text = item?.entry?.comment ?? listing?.property("Comment") ?? ""
        let alert = NSAlert()
        alert.messageText = String(localized: "Comment")
        alert.informativeText = text.isEmpty ? String(localized: "There is no comment.") : text
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    // MARK: Navigation

    func openRootFolder() {
        Task {
            guard await leaveNested(toDepth: 0) else { return }
            navigate(toPath: "")
        }
    }

    /// Favorites › Add folder to Favorites as › Bookmark N.
    func bookmark(slot: Int) {
        FolderBookmark.save(FolderBookmark(archivePath: rootArchiveURL.path, nestedPaths: nestedChain, folder: currentPath),
                            slot: slot)
    }
}

/// Starts a viewer, editor or diff program on files: an .app bundle, a command
/// line tool, or (when empty) `fallbackApp` / the default app.
enum ExternalProgram {
    @MainActor static func open(_ files: [URL], program: String, fallbackApp: URL?, window: NSWindow?) {
        let p = program.trimmingCharacters(in: .whitespaces)
        if p.isEmpty {
            if let app = fallbackApp {
                NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            } else {
                files.forEach { NSWorkspace.shared.open($0) }
            }
            return
        }
        let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        if url.pathExtension == "app" {
            NSWorkspace.shared.open(files, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { Task { @MainActor in Prompts.showError(error, title: String(localized: "Cannot start editor."), window: window) } }
            }
            return
        }
        let proc = Process()
        proc.executableURL = url
        proc.arguments = files.map(\.path)
        do { try proc.run() } catch {
            Prompts.showError(error, title: String(localized: "Cannot start editor."), window: window)
        }
    }
}
