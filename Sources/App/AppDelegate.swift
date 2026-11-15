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
    func showAddDialog(files: [URL]) {
        guard let engine = try? SevenZipEngine.located() else { _ = ensureEngine(); return }
        var window: NSWindow!
        let view = AddDialog(files: files, onCancel: { [weak self] in
            window.close()
            self?.addWindows.remove(window)
        }, onOK: { [weak self] archive, options in
            window.close()
            self?.addWindows.remove(window)
            Task { await self?.compress(files: files, to: archive, options: options, engine: engine) }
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

    private func compress(files: [URL], to archive: URL, options: AddOptions, engine: SevenZipEngine) async {
        // The app removes the sources itself (Trash or permanent, per Settings),
        // so 7zz's -sdel (always permanent) is not used.
        var engineOptions = options
        engineOptions.deleteAfterCompression = false
        do {
            let result = try await OperationController.run(title: String(localized: "Compressing \(archive.lastPathComponent)…"), parent: nil) { c in
                try await engine.add(files: files, to: archive, options: engineOptions, job: c.job)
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
            NSWorkspace.shared.activateFileViewerSelecting([produced])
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
    func openArchive(_ url: URL, thenExtract: Bool = false) {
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

/// Programmatic main menu.
@MainActor
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        let appName = "7-Zip"

        // App menu
        let app = NSMenu()
        app.addItem(withTitle: String(localized: "About \(appName)"), action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Settings…"), action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(withTitle: String(localized: "Permissions & Setup…"), action: #selector(AppDelegate.showOnboarding(_:)), keyEquivalent: "")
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
        file.addItem(withTitle: String(localized: "New Archive…"), action: #selector(AppDelegate.newArchive(_:)), keyEquivalent: "n")
        file.addItem(withTitle: String(localized: "Open…"), action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "o")
        // No "Open Recent" item here: NSDocumentController inserts its own
        // (populated, with "Clear Menu") right after the openDocument: item.
        file.addItem(.separator())
        file.addItem(ChecksumMethod.menuItem())
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Welcome Window"), action: #selector(AppDelegate.showWelcomeWindow(_:)), keyEquivalent: "")
        add(file, title: String(localized: "File"), to: main)

        // Edit
        let edit = NSMenu(title: String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, title: String(localized: "Edit"), to: main)

        // Archive (commands of the active archive window)
        let arc = NSMenu(title: String(localized: "Archive"))
        typealias W = ArchiveWindowController
        item(arc, String(localized: "Open"), #selector(W.openSelected(_:)), key: String(UnicodeScalar(NSDownArrowFunctionKey)!), mods: [.command])
        item(arc, String(localized: "Open Inside"), #selector(W.openInside(_:)))
        item(arc, String(localized: "Open Outside"), #selector(W.openOutside(_:)))
        item(arc, String(localized: "Quick Look"), #selector(W.quickLook(_:)), key: "y", mods: [.command])
        item(arc, String(localized: "Enclosing Folder"), #selector(W.goUp(_:)), key: String(UnicodeScalar(NSUpArrowFunctionKey)!), mods: [.command])
        arc.addItem(.separator())
        item(arc, String(localized: "Extract…"), #selector(W.extract(_:)), key: "e", mods: [.command])
        item(arc, String(localized: "Extract All…"), #selector(W.extractAll(_:)), key: "e", mods: [.command, .shift])
        item(arc, String(localized: "Test"), #selector(W.test(_:)), key: "t", mods: [.command])
        arc.addItem(.separator())
        item(arc, String(localized: "Add Files…"), #selector(W.addFiles(_:)), key: "a", mods: [.command, .shift])
        item(arc, String(localized: "New Folder…"), #selector(W.newFolder(_:)), key: "n", mods: [.command, .shift])
        item(arc, String(localized: "Rename…"), #selector(W.rename(_:)), key: "r", mods: [.command])
        item(arc, String(localized: "Delete…"), #selector(W.delete(_:)), key: String(UnicodeScalar(NSBackspaceCharacter)!), mods: [.command])
        arc.addItem(.separator())
        item(arc, String(localized: "Properties"), #selector(W.info(_:)), key: "i", mods: [.command])
        item(arc, String(localized: "Refresh"), #selector(W.refresh(_:)), key: "r", mods: [.command, .shift])
        add(arc, title: String(localized: "Archive"), to: main)

        // View
        let view = NSMenu(title: String(localized: "View"))
        view.addItem(withTitle: String(localized: "Show Toolbar"), action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "")
        view.addItem(withTitle: String(localized: "Customize Toolbar…"), action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
        let fs = view.addItem(withTitle: String(localized: "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        add(view, title: String(localized: "View"), to: main)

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
        help.addItem(withTitle: String(localized: "7-Zip Documentation"), action: #selector(HelpLinks.openDocs(_:)), keyEquivalent: "").target = HelpLinks.shared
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

final class HelpLinks: NSObject {
    static let shared = HelpLinks()
    @objc func openDocs(_ sender: Any?) {
        if let url = URL(string: "https://www.7-zip.org/") { NSWorkspace.shared.open(url) }
    }
}
