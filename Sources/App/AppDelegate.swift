// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import SevenZipKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?

    private var welcomeWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var addWindows: Set<NSWindow> = []
    /// Launched by a Finder menu command: don't show the welcome window.
    private var launchedForCommand = false
    /// A file was opened (archive or checksum file): don't show the welcome window.
    /// Set before any window appears, since a checksum report shows only after its test.
    var openedFiles = false

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        AppSettings.migrateObsoleteSettings()
        AppLanguage.syncFinderMenuLanguage()
        AppSettings.cleanStaleTemp()
        AppSettings.applyEngineOptions()
        AppIconStyle.current.apply()
        // The first document controller created becomes NSDocumentController.shared.
        _ = ArchiveDocumentController()
        _ = QuickActions.token  // make sure the Finder extension has a token to read
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: nil)
        RarHelp.refreshAvailability()
        QuickLookCache.resetIfTypesChanged()
        #if DEBUG
        SelfTest.runIfRequested()
        EncryptionSelfTest.runIfRequested()
        let env = ProcessInfo.processInfo.environment
        if env["SEVENZIPMANAGER_SELFTEST"] != nil || env["SEVENZIPMANAGER_ENCTEST"] != nil { return }
        #endif
        // First run: offer the macOS settings the app needs.
        if !UserDefaults.standard.bool(forKey: "OnboardingShown") && !launchedForCommand {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showOnboarding(nil) }
        }
        // Show the welcome window if launched without documents.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if self.shouldShowWelcomeAtLaunch { self.showWelcome() }
        }
    }

    /// Launched with nothing to show: no files, no Finder command, no open window.
    var shouldShowWelcomeAtLaunch: Bool {
        !openedFiles && !launchedForCommand && NSDocumentController.shared.documents.isEmpty && addWindows.isEmpty
            && !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0 !== welcomeWindow })
    }

    func applicationWillBecomeActive(_ notification: Notification) {
        // A 7zz may have been installed or removed while the app was in the background.
        SevenZipLocator.invalidateCache()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWelcome() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppSettings.cleanTempRoot()
    }

    /// Quitting while a window is inside a modified nested archive: offer to write
    /// the changes back first (like closing the window).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let models = NSDocumentController.shared.documents.compactMap { ($0 as? ArchiveDocument)?.model }
            .filter { $0.hasPendingNestedChanges || !$0.unsavedEditedFiles.isEmpty }
        guard !models.isEmpty else { return .terminateNow }
        Task { @MainActor in
            for m in models {
                guard await m.confirmCloseWithEditedFiles(),
                      await m.leaveNested(toDepth: 0, allowCancel: true) else {
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Closing the last window quits, as in Preview (unless turned off in Settings). Checked after any window
    /// closes (not via applicationShouldTerminateAfterLastWindowClosed): a window
    /// is often replaced by another one (Add dialog → progress window), and a
    /// running operation or a minimized progress window keeps the app alive.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func windowWillClose(_ note: Notification) {
        guard let closing = note.object as? NSWindow, !(closing is NSPanel && closing.styleMask.contains(.nonactivatingPanel)) else { return }
        scheduleQuitCheck()
    }

    /// Also called when an operation ends (a Finder command may never show a window).
    func scheduleQuitCheck() {
        // Let the next window (progress, result, Extract dialog…) appear first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.quitIfNoWindows() }
    }

    private func quitIfNoWindows() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["SEVENZIPMANAGER_SELFTEST"] != nil || env["SEVENZIPMANAGER_ENCTEST"] != nil { return }
        #endif
        guard AppSettings.quitAfterLastWindow, !OperationController.isAnyRunning, NSApp.modalWindow == nil else { return }
        let open = NSApp.windows.contains { w in
            (w.isVisible || w.isMiniaturized) && w.canBecomeMain || (w.isVisible && w.styleMask.contains(.titled))
        }
        if !open { NSApp.terminate(nil) }
    }

    // MARK: Welcome

    func showWelcome() {
        if let w = welcomeWindow {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let view = WelcomeView(
            onOpen: { [weak self] in self?.openDocument(nil) },
            onNew: { [weak self] in self?.newArchive(nil) })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "7-Zip"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        welcomeWindow = w
    }

    func closeWelcome() {
        welcomeWindow?.close()
    }

    // MARK: Menu actions

    @objc func openDocument(_ sender: Any?) {
        guard ensureEngine() else { return }
        NSDocumentController.shared.beginOpenPanel { urls in
            guard let urls else { return }
            for url in urls { self.openArchive(url) }
        }
    }

    @objc func newArchive(_ sender: Any?) {
        guard ensureEngine() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose files and folders to add to a new archive")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        showAddDialog(files: panel.urls)
    }

    /// Shows the Add to Archive dialog for files on disk and runs the compression.
    func showAddDialog(files: [URL], email: Bool = false) {
        guard let engine = try? SevenZipEngine.located() else { _ = ensureEngine(); return }
        var window: NSWindow!
        let view = AddDialog(files: files, onCancel: { [weak self] in
            window.close()
            self?.addWindows.remove(window)
        }, onOK: { [weak self] archive, options in
            window.close()
            self?.addWindows.remove(window)
            Task { await self?.compress(files: files, to: archive, options: options, engine: engine, email: email) }
        })
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = String(localized: "Add to Archive")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        addWindows.insert(window)
        closeWelcome()
        window.makeKeyAndOrderFront(nil)
    }

    private func compress(files sources: [URL], to archive: URL, options: AddOptions, engine: SevenZipEngine, email: Bool) async {
        // The target archive is one of the sources: skip it (or refuse if it is the only one).
        let (files, skipped) = SelfAdd.split(sources, archives: [archive])
        guard !files.isEmpty else { SelfAdd.showCannotAdd(window: nil); return }
        defer { if !skipped.isEmpty { SelfAdd.showSkipped(skipped, window: nil) } }
        // The app removes the sources itself (Trash or permanent, per Settings),
        // so 7zz's -sdel (always permanent) is not used.
        var engineOptions = options
        engineOptions.deleteAfterCompression = false
        engineOptions.excludedJunk = AppSettings.excludedJunk
        do {
            let result = try await OperationController.run(title: String(localized: "Compressing \(archive.lastPathComponent)…"), parent: nil,
                                                           kind: .compressing, path: archive.path) { c in
                c.setTotals(await Task.detached { ProgressTotals.ofFiles(files, output: archive) }.value)
                return try await engine.add(files: files, to: archive, options: engineOptions, job: c.job)
            }
            if result.hasWarnings {
                Prompts.showError(SevenZipError.failed(code: 1, message: ArchiveViewModel.summary(result)),
                                  title: String(localized: "Compression finished with warnings"), window: nil)
            }
            let produced = options.volumeSize != nil ? URL(fileURLWithPath: archive.path + ".001") : archive
            if options.deleteAfterCompression {
                if result.hasWarnings {
                    Prompts.showError(SevenZipError.failed(code: 1, message: String(localized: "The original files were kept because compression finished with warnings.")),
                                      title: String(localized: "Files not deleted"), window: nil)
                } else {
                    // Remove only what is in the archive now (Freshen skips new files).
                    let listing = try? await engine.list(archive: produced, password: options.password)
                    let stored = await Task.detached {
                        listing?.storedSources(files, pathMode: options.pathMode) ?? []
                    }.value
                    Self.removeSources(stored)
                    let kept = files.filter { !stored.contains($0) }
                    if !kept.isEmpty {
                        Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "These files are not in the archive, so they were kept:\n") +
                                          kept.map(\.lastPathComponent).joined(separator: "\n")),
                                          title: String(localized: "Files not deleted"), window: nil)
                    }
                }
            }
            if email, let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [produced]) {
                // "Compress and email…"
                service.perform(withItems: [produced])
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([produced])
            }
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot create \(archive.lastPathComponent)"), window: nil)
        }
    }

    /// Moves the files to the Trash or deletes them, per Settings › Advanced.
    static func removeSources(_ files: [URL]) {
        let fm = FileManager.default
        var failed: [String] = []
        for f in files {
            do {
                switch AppSettings.deleteAfterCompressionMode {
                case .trash: try fm.trashItem(at: f, resultingItemURL: nil)
                case .permanent: try fm.removeItem(at: f)
                }
            } catch {
                failed.append(f.lastPathComponent)
            }
        }
        if !failed.isEmpty {
            Prompts.showError(SevenZipError.failed(code: 0, message: failed.joined(separator: "\n")),
                              title: String(localized: "Some files could not be deleted"), window: nil)
        }
    }

    @objc func showOnboarding(_ sender: Any?) {
        UserDefaults.standard.set(true, forKey: "OnboardingShown")
        if let w = onboardingWindow {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let view = OnboardingView(onDone: { [weak self] in self?.onboardingWindow?.close() })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = String(localized: "Set Up 7-Zip")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        onboardingWindow = w
    }

    @objc func showSettings(_ sender: Any?) {
        showSettings(tab: nil)
    }

    /// Opens Settings, on `tab` if given (else the last tab shown).
    func showSettings(tab: SettingsTab?) {
        if let w = settingsWindow {
            if let tab { (w.contentViewController as? SettingsWindow)?.select(tab, animate: true) }
            w.makeKeyAndOrderFront(nil)
            return
        }
        if let tab { UserDefaults.standard.set(tab.rawValue, forKey: SettingsWindow.tabKey) }
        let w = SettingsWindow.make()
        w.makeKeyAndOrderFront(nil)
        settingsWindow = w
    }

    @objc func showWelcomeWindow(_ sender: Any?) { showWelcome() }

    @objc func showAbout(_ sender: Any?) {
        let credits = Support.aboutCredits(font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                           color: NSColor.secondaryLabelColor)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "7-Zip"])
    }

    /// File › CRC SHA without an archive window: checksums of files chosen on disk.
    @objc func calculateChecksum(_ sender: Any?) {
        guard ensureEngine(), let engine = try? SevenZipEngine.located() else { return }
        let method = (sender as? NSMenuItem)?.representedObject as? String ?? "CRC32"
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Calculate")
        panel.message = String(localized: "Choose files to calculate checksums for")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task { await QuickActions.showChecksums(panel.urls, method: method, engine: engine) }
    }

    /// File › CRC SHA › "SHA-256 -> name.sha256" without an archive window: for files chosen on disk.
    @objc func writeChecksumFile(_ sender: Any?) {
        guard ensureEngine(), let engine = try? SevenZipEngine.located() else { return }
        let ext = (sender as? NSMenuItem)?.representedObject as? String ?? "sha256"
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Calculate")
        panel.message = String(localized: "Choose files to calculate checksums for")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task { await QuickActions.writeChecksumFile(panel.urls, extension: ext, engine: engine) }
    }

    /// Returns false (and shows the install hint) when 7zz is missing.
    private func ensureEngine() -> Bool {
        if SevenZipLocator.locate() != nil { return true }
        showWelcome()
        return false
    }

    // MARK: Opening files (Finder double-click / drag on Dock icon)

    /// Double-clicked .sha256 / .sha1 / .sha512 / .md5: verify the listed files
    /// (as "Test archive : Checksum") and show the result; nothing is extracted.
    func verifyChecksumFiles(_ urls: [URL]) {
        openedFiles = true
        guard let engine = try? SevenZipEngine.located() else { _ = ensureEngine(); return }
        closeWelcome()
        Task { await ChecksumVerify.verify(urls, engine: engine) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let commands = urls.filter { $0.scheme == FinderMenuSettings.urlScheme }
        if !commands.isEmpty {
            launchedForCommand = true
            commands.forEach(QuickActions.handle)
        }
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { openedFiles = true }
        guard !files.isEmpty, ensureEngine() else { return }
        let checksums = files.filter(FinderMenuSettings.isChecksumFile)
        if !checksums.isEmpty { verifyChecksumFiles(checksums) }
        files.filter { !FinderMenuSettings.isChecksumFile($0) }.forEach { openArchive($0) }
    }

    /// Double-clicked archive with Settings › Extraction › "Double-clicking an archive"
    /// set to extract: extracts it like the Finder menu's Extract commands (which also
    /// apply "After extracting a whole archive").
    func extractOnDoubleClick(_ url: URL) {
        guard ensureEngine(), let engine = try? SevenZipEngine.located() else { return }
        launchedForCommand = true
        closeWelcome()
        let toSubfolder = AppSettings.doubleClickAction == .extractToFolder
        Task { await QuickActions.extract([url], engine: engine, toSubfolder: toSubfolder) }
    }

    /// Opens an archive window; optionally shows its Extract dialog once loaded.
    /// `type`: "Open as archive ›" (7zz -t); applies to this file until the app quits.
    func openArchive(_ url: URL, thenExtract: Bool = false, type: String? = nil) {
        openedFiles = true
        if FinderMenuSettings.isChecksumFile(url) && type == nil {
            verifyChecksumFiles([url])
            return
        }
        let typeChanged = SevenZipEngine.openType(for: url) != type
        SevenZipEngine.setOpenType(type, for: url)
        if typeChanged, let doc = NSDocumentController.shared.document(for: url) as? ArchiveDocument {
            doc.model?.reload()
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { doc, _, error in
            if let error { NSApp.presentError(error) }
            guard let doc = doc as? ArchiveDocument else { return }
            self.closeWelcome()
            guard thenExtract, let model = doc.model else { return }
            Task { @MainActor in
                for _ in 0..<600 where model.listing == nil && model.loadError == nil {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if model.listing != nil { model.showExtractDialog(selectionOnly: false) }
            }
        }
    }
}

/// Programmatic main menu, laid out like Finder's (File, Edit, View, Go) plus
/// Archive and Tools.
@MainActor
enum MainMenu {
    static func key(_ c: Int) -> String { String(UnicodeScalar(UInt16(c)).map(Character.init) ?? " ") }

    static func build() -> NSMenu {
        let main = NSMenu()
        let appName = "7-Zip"
        typealias W = ArchiveWindowController
        typealias A = AppDelegate

        // App menu
        let app = NSMenu()
        app.addItem(withTitle: String(localized: "About \(appName)"), action: #selector(A.showAbout(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Settings…"), action: #selector(A.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        let services = NSMenu()
        let servicesItem = app.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide \(appName)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = app.addItem(withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app, title: appName, to: main)

        // File
        let file = NSMenu(title: String(localized: "File"))
        item(file, String(localized: "New Archive…"), #selector(A.newArchive(_:)), key: "n", mods: [.command])
        item(file, String(localized: "Open…"), #selector(A.openDocument(_:)), key: "o", mods: [.command])
        // NSDocumentController inserts "Open Recent" right after openDocument:.
        file.addItem(.separator())
        item(file, String(localized: "Open"), #selector(W.openSelected(_:)), key: key(NSDownArrowFunctionKey), mods: [.command])
        item(file, String(localized: "Open Inside"), #selector(W.openInside(_:)), key: key(NSDownArrowFunctionKey), mods: [.command, .option])
        let openWith = NSMenu(title: String(localized: "Open With"))
        openWith.delegate = MenuUpdater.shared
        MenuUpdater.shared.openWithMenu = openWith
        file.addItem(withTitle: String(localized: "Open With"), action: nil, keyEquivalent: "").submenu = openWith
        item(file, String(localized: "Quick Look"), #selector(W.quickLook(_:)), key: "y", mods: [.command])
        file.addItem(.separator())
        item(file, String(localized: "Get Info"), #selector(W.info(_:)), key: "i", mods: [.command])
        item(file, String(localized: "Rename"), #selector(W.rename(_:)))
        item(file, String(localized: "Delete"), #selector(W.delete(_:)), key: key(NSBackspaceCharacter), mods: [.command])
        item(file, String(localized: "Comment…"), #selector(W.comment(_:)))
        file.addItem(ChecksumMethod.menuItem())
        file.addItem(.separator())
        item(file, String(localized: "New Folder"), #selector(W.newFolder(_:)), key: "n", mods: [.command, .shift])
        file.addItem(.separator())
        item(file, String(localized: "Split file…"), #selector(A.splitFile(_:)))
        item(file, String(localized: "Combine files…"), #selector(A.combineFiles(_:)))
        file.addItem(.separator())
        item(file, String(localized: "Close"), #selector(NSWindow.performClose(_:)), key: "w", mods: [.command])
        item(file, String(localized: "Welcome Window"), #selector(A.showWelcomeWindow(_:)))
        add(file, title: String(localized: "File"), to: main)

        // Edit
        let edit = NSMenu(title: String(localized: "Edit"))
        item(edit, String(localized: "Undo"), Selector(("undo:")), key: "z", mods: [.command])
        item(edit, String(localized: "Redo"), Selector(("redo:")), key: "z", mods: [.command, .shift])
        edit.addItem(.separator())
        item(edit, String(localized: "Cut"), #selector(NSText.cut(_:)), key: "x", mods: [.command])
        item(edit, String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c", mods: [.command])
        item(edit, String(localized: "Paste"), #selector(NSText.paste(_:)), key: "v", mods: [.command])
        edit.addItem(.separator())
        item(edit, String(localized: "Select All"), #selector(NSText.selectAll(_:)), key: "a", mods: [.command])
        item(edit, String(localized: "Deselect All"), #selector(W.deselectAll(_:)), key: "a", mods: [.command, .option])
        item(edit, String(localized: "Invert Selection"), #selector(W.invertSelection(_:)))
        item(edit, String(localized: "Select…"), #selector(W.selectByMask(_:)))
        item(edit, String(localized: "Deselect…"), #selector(W.deselectByMask(_:)))
        item(edit, String(localized: "Select by Type"), #selector(W.selectByType(_:)))
        item(edit, String(localized: "Deselect by Type"), #selector(W.deselectByType(_:)))
        add(edit, title: String(localized: "Edit"), to: main)

        // Archive (toolbar commands)
        let arc = NSMenu(title: String(localized: "Archive"))
        item(arc, String(localized: "Add Files…"), #selector(W.addFiles(_:)), key: "a", mods: [.command, .shift])
        item(arc, String(localized: "Extract…"), #selector(W.extract(_:)), key: "e", mods: [.command])
        item(arc, String(localized: "Extract All…"), #selector(W.extractAll(_:)), key: "e", mods: [.command, .shift])
        item(arc, String(localized: "Test"), #selector(W.test(_:)), key: "t", mods: [.command])
        add(arc, title: String(localized: "Archive"), to: main)

        // View
        let view = NSMenu(title: String(localized: "View"))
        let sorts: [(String, SortKey, String)] = [
            (String(localized: "Name"), .name, "1"), (String(localized: "Type"), .type, "2"),
            (String(localized: "Date"), .modified, "5"), (String(localized: "Size"), .size, "6"),
            (String(localized: "Unsorted"), .unsorted, ""),
        ]
        let sortMenu = NSMenu(title: String(localized: "Sort By"))
        for (title, k, digit) in sorts {
            let i = sortMenu.addItem(withTitle: title, action: #selector(W.sortBy(_:)), keyEquivalent: digit)
            i.keyEquivalentModifierMask = [.command, .option, .control]
            i.representedObject = k.rawValue
        }
        view.addItem(withTitle: String(localized: "Sort By"), action: nil, keyEquivalent: "").submenu = sortMenu
        item(view, String(localized: "Flat View"), #selector(W.toggleFlatView(_:)))
        view.addItem(.separator())
        item(view, String(localized: "Refresh"), #selector(W.refresh(_:)), key: "r", mods: [.command])
        item(view, String(localized: "Auto Refresh"), #selector(A.toggleAutoRefresh(_:)))
        view.addItem(.separator())
        item(view, String(localized: "Show Toolbar"), #selector(NSWindow.toggleToolbarShown(_:)), key: "t", mods: [.command, .option])
        item(view, String(localized: "Customize Toolbar…"), #selector(NSWindow.runToolbarCustomizationPalette(_:)))
        add(view, title: String(localized: "View"), to: main)

        // Go (as in Finder)
        let go = NSMenu(title: String(localized: "Go"))
        item(go, String(localized: "Back"), #selector(W.goBack(_:)), key: "[", mods: [.command])
        item(go, String(localized: "Forward"), #selector(W.goForward(_:)), key: "]", mods: [.command])
        item(go, String(localized: "Enclosing Folder"), #selector(W.goUp(_:)), key: key(NSUpArrowFunctionKey), mods: [.command])
        item(go, String(localized: "Top Level"), #selector(W.openRootFolder(_:)), key: key(NSUpArrowFunctionKey), mods: [.command, .shift])
        add(go, title: String(localized: "Go"), to: main)

        // Tools
        let tools = NSMenu(title: String(localized: "Tools"))
        item(tools, String(localized: "Benchmark"), #selector(A.runBenchmark(_:)))
        add(tools, title: String(localized: "Tools"), to: main)

        // Window
        let window = NSMenu(title: String(localized: "Window"))
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(window, title: String(localized: "Window"), to: main)
        NSApp.windowsMenu = window

        // Help
        let help = NSMenu(title: String(localized: "Help"))
        help.addItem(withTitle: String(localized: "Contents…"), action: #selector(HelpLinks.openDocs(_:)), keyEquivalent: "?").target = HelpLinks.shared
        help.addItem(.separator())
        help.addItem(withTitle: String(localized: "Sponsor on GitHub…"), action: #selector(SupportLinks.openSponsors(_:)), keyEquivalent: "").target = SupportLinks.shared
        help.addItem(withTitle: String(localized: "Buy Me a Coffee (Ko-fi)…"), action: #selector(SupportLinks.openKofi(_:)), keyEquivalent: "").target = SupportLinks.shared
        help.addItem(.separator())
        help.addItem(withTitle: String(localized: "Privacy Policy…"), action: #selector(SupportLinks.openPrivacy(_:)), keyEquivalent: "").target = SupportLinks.shared
        help.addItem(withTitle: String(localized: "About \(appName)"), action: #selector(A.showAbout(_:)), keyEquivalent: "")
        add(help, title: String(localized: "Help"), to: main)
        NSApp.helpMenu = help

        return main
    }

    private static func add(_ menu: NSMenu, title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        menu.title = title
        main.addItem(item)
    }

    private static func item(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", mods: NSEvent.ModifierFlags = []) {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
    }
}

/// Rebuilds File › Open With for the selection of the front archive window.
@MainActor
final class MenuUpdater: NSObject, NSMenuDelegate {
    static let shared = MenuUpdater()
    weak var openWithMenu: NSMenu?

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === openWithMenu else { return }
        let model = (NSApp.mainWindow?.windowController as? ArchiveWindowController)?.model
        OpenWithMenu.populate(menu, for: model?.selectedNodes ?? [])
    }
}

final class HelpLinks: NSObject {
    static let shared = HelpLinks()
    @objc func openDocs(_ sender: Any?) {
        if let url = URL(string: "https://www.7-zip.org/") { NSWorkspace.shared.open(url) }
    }
}
