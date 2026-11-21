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

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        AppSettings.applyEngineOptions()
        AppIconStyle.current.apply()
        _ = NSDocumentController.shared
        _ = QuickActions.token  // make sure the Finder extension has a token to read
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        SelfTest.runIfRequested()
        if ProcessInfo.processInfo.environment["SEVENZIPMANAGER_SELFTEST"] != nil { return }
        #endif
        // First run: offer the macOS settings the app needs.
        if !UserDefaults.standard.bool(forKey: "OnboardingShown") && !launchedForCommand {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showOnboarding(nil) }
        }
        // Show the welcome window if launched without documents.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if NSDocumentController.shared.documents.isEmpty && self.addWindows.isEmpty && !self.launchedForCommand
                && !NSApp.windows.contains(where: { $0.isVisible && $0.windowController is ArchiveWindowController }) {
                self.showWelcome()
            }
        }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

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
            for url in urls {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { doc, _, error in
                    if let error { NSApp.presentError(error) }
                    if doc != nil { self.closeWelcome() }
                }
            }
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
            if options.deleteAfterCompression {
                if result.hasWarnings {
                    Prompts.showError(SevenZipError.failed(code: 1, message: String(localized: "The original files were kept because compression finished with warnings.")),
                                      title: String(localized: "Files not deleted"), window: nil)
                } else {
                    Self.removeSources(files)
                }
            }
            let produced = options.volumeSize != nil ? URL(fileURLWithPath: archive.path + ".001") : archive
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
        if let w = settingsWindow {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        w.title = String(localized: "Settings")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        settingsWindow = w
    }

    @objc func showWelcomeWindow(_ sender: Any?) { showWelcome() }

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: String(localized: "Unofficial macOS front-end using the 7-Zip engine by Igor Pavlov."),
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor])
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

    /// Returns false (and shows the install hint) when 7zz is missing.
    private func ensureEngine() -> Bool {
        if SevenZipLocator.locate() != nil { return true }
        showWelcome()
        return false
    }

    // MARK: Opening files (Finder double-click / drag on Dock icon)

    func application(_ application: NSApplication, open urls: [URL]) {
        let commands = urls.filter { $0.scheme == FinderMenuSettings.urlScheme }
        if !commands.isEmpty {
            launchedForCommand = true
            commands.forEach(QuickActions.handle)
        }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty, ensureEngine() else { return }
        files.forEach { openArchive($0) }
    }

    /// Opens an archive window; optionally shows its Extract dialog once loaded.
    func openArchive(_ url: URL, thenExtract: Bool = false, type: String? = nil) {
        // "Open archive ›" type: applies to listing/extraction of this file.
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

/// Programmatic main menu, laid out like Windows 7-Zip's File Manager (File =
/// the list's context menu, Edit, View, Favorites, Tools, Help) with Mac shortcuts.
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
        app.addItem(withTitle: String(localized: "Permissions & Setup…"), action: #selector(A.showOnboarding(_:)), keyEquivalent: "")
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

        // File (= the list's context menu, as in 7-Zip)
        let file = NSMenu(title: String(localized: "File"))
        item(file, String(localized: "New Archive…"), #selector(A.newArchive(_:)), key: "n", mods: [.command])
        item(file, String(localized: "Open…"), #selector(A.openDocument(_:)), key: "o", mods: [.command])
        // NSDocumentController inserts "Open Recent" right after openDocument:.
        file.addItem(.separator())
        item(file, String(localized: "Open"), #selector(W.openSelected(_:)), key: key(NSDownArrowFunctionKey), mods: [.command])
        item(file, String(localized: "Open Inside"), #selector(W.openInside(_:)), key: key(NSDownArrowFunctionKey), mods: [.command, .option])
        item(file, String(localized: "Open Inside *"), #selector(W.openInsideAny(_:)))
        item(file, String(localized: "Open Inside #"), #selector(W.openInsideParser(_:)))
        item(file, String(localized: "Open Outside"), #selector(W.openOutside(_:)), key: key(NSDownArrowFunctionKey), mods: [.command, .shift])
        item(file, String(localized: "View"), #selector(W.view(_:)), key: "y", mods: [.command])
        item(file, String(localized: "Edit"), #selector(W.edit(_:)), key: "e", mods: [.command, .option])
        item(file, String(localized: "Diff"), #selector(W.diff(_:)))
        file.addItem(.separator())
        item(file, String(localized: "Rename"), #selector(W.rename(_:)), key: "r", mods: [.command])
        item(file, String(localized: "Copy To…"), #selector(W.copyTo(_:)), key: "c", mods: [.command, .option])
        item(file, String(localized: "Move To…"), #selector(W.moveTo(_:)), key: "v", mods: [.command, .option])
        item(file, String(localized: "Delete"), #selector(W.delete(_:)), key: key(NSBackspaceCharacter), mods: [.command])
        file.addItem(.separator())
        item(file, String(localized: "Split file…"), #selector(A.splitFile(_:)))
        item(file, String(localized: "Combine files…"), #selector(A.combineFiles(_:)))
        file.addItem(.separator())
        item(file, String(localized: "Properties"), #selector(W.info(_:)), key: "i", mods: [.command])
        item(file, String(localized: "Comment…"), #selector(W.comment(_:)))
        file.addItem(ChecksumMethod.menuItem())
        file.addItem(.separator())
        item(file, String(localized: "Create Folder"), #selector(W.newFolder(_:)), key: "n", mods: [.command, .shift])
        item(file, String(localized: "Create File"), #selector(W.createFile(_:)), key: "n", mods: [.command, .option])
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
        item(edit, String(localized: "Invert Selection"), #selector(W.invertSelection(_:)), key: "i", mods: [.command, .shift])
        item(edit, String(localized: "Select…"), #selector(W.selectByMask(_:)), key: "=", mods: [.command])
        item(edit, String(localized: "Deselect…"), #selector(W.deselectByMask(_:)), key: "-", mods: [.command])
        edit.addItem(.separator())
        item(edit, String(localized: "Select by Type"), #selector(W.selectByType(_:)))
        item(edit, String(localized: "Deselect by Type"), #selector(W.deselectByType(_:)))
        add(edit, title: String(localized: "Edit"), to: main)

        // Archive (toolbar commands)
        let arc = NSMenu(title: String(localized: "Archive"))
        item(arc, String(localized: "Add Files…"), #selector(W.addFiles(_:)), key: "a", mods: [.command, .shift])
        item(arc, String(localized: "Extract…"), #selector(W.extract(_:)), key: "e", mods: [.command])
        item(arc, String(localized: "Extract All…"), #selector(W.extractAll(_:)), key: "e", mods: [.command, .shift])
        item(arc, String(localized: "Test"), #selector(W.test(_:)), key: "t", mods: [.command])
        arc.addItem(.separator())
        item(arc, String(localized: "Quick Look"), #selector(W.quickLook(_:)))
        add(arc, title: String(localized: "Archive"), to: main)

        // View
        let view = NSMenu(title: String(localized: "View"))
        item(view, String(localized: "Small Icons"), #selector(A.setSmallIcons(_:)))
        item(view, String(localized: "Large Icons"), #selector(A.setLargeIcons(_:)))
        view.addItem(.separator())
        let sorts: [(String, SortKey, String)] = [
            (String(localized: "Name"), .name, "1"), (String(localized: "Type"), .type, "2"),
            (String(localized: "Date"), .modified, "5"), (String(localized: "Size"), .size, "6"),
            (String(localized: "Unsorted"), .unsorted, ""),
        ]
        for (title, k, digit) in sorts {
            let i = view.addItem(withTitle: title, action: #selector(W.sortBy(_:)), keyEquivalent: digit)
            i.keyEquivalentModifierMask = [.command, .option, .control]
            i.representedObject = k.rawValue
        }
        view.addItem(.separator())
        item(view, String(localized: "Flat View"), #selector(W.toggleFlatView(_:)))
        let time = NSMenu(title: String(localized: "Time"))
        for f in DateColumnFormat.allCases {
            let i = time.addItem(withTitle: f.title, action: #selector(A.setDateFormat(_:)), keyEquivalent: "")
            i.representedObject = f.rawValue
        }
        time.addItem(.separator())
        time.addItem(withTitle: "UTC", action: #selector(A.toggleDateUTC(_:)), keyEquivalent: "")
        let timeItem = view.addItem(withTitle: String(localized: "Time"), action: nil, keyEquivalent: "")
        timeItem.submenu = time
        let bars = NSMenu(title: String(localized: "Toolbars"))
        bars.addItem(withTitle: String(localized: "Show Toolbar"), action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "")
        bars.addItem(withTitle: String(localized: "Show Buttons Text"), action: #selector(A.toggleToolbarText(_:)), keyEquivalent: "")
        bars.addItem(withTitle: String(localized: "Customize Toolbar…"), action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
        let barsItem = view.addItem(withTitle: String(localized: "Toolbars"), action: nil, keyEquivalent: "")
        barsItem.submenu = bars
        view.addItem(.separator())
        item(view, String(localized: "Open Root Folder"), #selector(W.openRootFolder(_:)), key: "\\", mods: [.command])
        item(view, String(localized: "Up One Level"), #selector(W.goUp(_:)), key: key(NSUpArrowFunctionKey), mods: [.command])
        let history = NSMenu(title: String(localized: "Folders History"))
        history.delegate = MenuUpdater.shared
        let historyItem = view.addItem(withTitle: String(localized: "Folders History"), action: nil, keyEquivalent: "")
        historyItem.submenu = history
        MenuUpdater.shared.historyMenu = history
        item(view, String(localized: "Refresh"), #selector(W.refresh(_:)), key: "r", mods: [.command, .shift])
        item(view, String(localized: "Auto Refresh"), #selector(A.toggleAutoRefresh(_:)))
        add(view, title: String(localized: "View"), to: main)

        // Favorites
        let fav = NSMenu(title: String(localized: "Favorites"))
        fav.delegate = MenuUpdater.shared
        MenuUpdater.shared.favoritesMenu = fav
        MenuUpdater.shared.rebuildFavorites(fav)
        add(fav, title: String(localized: "Favorites"), to: main)

        // Tools
        let tools = NSMenu(title: String(localized: "Tools"))
        item(tools, String(localized: "Options…"), #selector(A.showSettings(_:)))
        item(tools, String(localized: "Benchmark"), #selector(A.runBenchmark(_:)))
        item(tools, String(localized: "Delete Temporary Files…"), #selector(A.deleteTemporaryFiles(_:)))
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

/// Rebuilds the dynamic menus (Folders History, Favorites) when they open.
@MainActor
final class MenuUpdater: NSObject, NSMenuDelegate {
    static let shared = MenuUpdater()
    weak var historyMenu: NSMenu?
    weak var favoritesMenu: NSMenu?

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === historyMenu { rebuildHistory(menu) }
        if menu === favoritesMenu { rebuildFavorites(menu) }
    }

    private var currentModel: ArchiveViewModel? {
        (NSApp.mainWindow?.windowController as? ArchiveWindowController)?.model
    }

    func rebuildHistory(_ menu: NSMenu) {
        menu.removeAllItems()
        let entries = currentModel?.history ?? []
        if entries.isEmpty {
            menu.addItem(withTitle: String(localized: "Empty"), action: nil, keyEquivalent: "").isEnabled = false
        }
        for e in entries {
            let i = menu.addItem(withTitle: e.title, action: #selector(ArchiveWindowController.openHistory(_:)), keyEquivalent: "")
            i.representedObject = e
        }
    }

    /// "Add folder to Favorites as › Bookmark 0–9" (⌥⇧⌘0–9) and the bookmarks (⌥⌘0–9).
    func rebuildFavorites(_ menu: NSMenu) {
        menu.removeAllItems()
        let sub = NSMenu(title: String(localized: "Add folder to Favorites as"))
        let bookmarks = FolderBookmark.load()
        for n in 0...9 {
            let title = String(localized: "Bookmark \(n)") + (bookmarks[n].map { " — \($0.title)" } ?? "")
            let i = sub.addItem(withTitle: title, action: #selector(ArchiveWindowController.addBookmark(_:)), keyEquivalent: "\(n)")
            i.keyEquivalentModifierMask = [.command, .option, .shift]
            i.tag = n
        }
        let add = menu.addItem(withTitle: String(localized: "Add folder to Favorites as"), action: nil, keyEquivalent: "")
        add.submenu = sub
        menu.addItem(.separator())
        for n in 0...9 {
            let i = menu.addItem(withTitle: bookmarks[n]?.title ?? "-", action: #selector(AppDelegate.openBookmark(_:)), keyEquivalent: "\(n)")
            i.keyEquivalentModifierMask = [.command, .option]
            i.tag = n
        }
    }
}

final class HelpLinks: NSObject {
    static let shared = HelpLinks()
    @objc func openDocs(_ sender: Any?) {
        if let url = URL(string: "https://www.7-zip.org/") { NSWorkspace.shared.open(url) }
    }
}
