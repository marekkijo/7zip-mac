// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import os
import SevenZipKit

/// Read-only (viewer) NSDocument for an archive. The archive is never loaded
/// into memory; 7zz lists and modifies it in place.
@objc(ArchiveDocument)
final class ArchiveDocument: NSDocument {
    private(set) var model: ArchiveViewModel?
    private var reloadWorkItem: DispatchWorkItem?

    override class var autosavesInPlace: Bool { false }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }
    override var isEntireFileLoaded: Bool { false }

    override func read(from url: URL, ofType typeName: String) throws {
        guard SevenZipLocator.locate() != nil else {
            DispatchQueue.main.async { AppDelegate.shared?.showWelcome() }
            #if LITE
            let info = [NSLocalizedDescriptionKey: String(localized: "7-Zip (7zz) is not installed."),
                        NSLocalizedRecoverySuggestionErrorKey: String(localized: "Install it with Homebrew:\n\nbrew install sevenzip")]
            #else
            let info = [NSLocalizedDescriptionKey: String(localized: "7-Zip (7zz) is missing from the app."),
                        NSLocalizedRecoverySuggestionErrorKey: String(localized: "Download and install the app again.")]
            #endif
            throw NSError(domain: "SevenZipManager", code: 1, userInfo: info)
        }
        if let model {
            DispatchQueue.main.async { model.reload() }
        }
    }

    override func makeWindowControllers() {
        guard let url = fileURL, let engine = try? SevenZipEngine.located() else {
            // Don't keep a document without a window: opening the file again would show nothing.
            ArchiveDocumentController.log.error("No window for \(self.fileURL?.path ?? "-", privacy: .private): 7zz not found")
            DispatchQueue.main.async { self.close() }
            return
        }
        let model = ArchiveViewModel(archiveURL: url, engine: engine)
        model.document = self
        self.model = model
        let wc = ArchiveWindowController(model: model)
        addWindowController(wc)
        AppDelegate.shared?.closeWelcome()
        model.reload()
        Support.archiveOpened()
    }

    override func close() {
        model?.cleanup()
        super.close()
    }

    // MARK: File presenting
    // 7zz rewrites archives via a temp file + rename. Don't let NSDocument treat
    // that as the document moving or being deleted; just refresh the listing.

    override func presentedItemDidChange() {
        DispatchQueue.main.async { [weak self] in self?.scheduleExternalReload() }
    }

    /// Renamed or moved in Finder: follow it. A 7zz rewrite ends with the file
    /// back at its old path, so only a move that leaves nothing there counts.
    override func presentedItemDidMove(to newURL: URL) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let model = self.model else { return }
            let fm = FileManager.default
            if fm.fileExists(atPath: newURL.path), !fm.fileExists(atPath: model.rootArchiveURL.path) {
                self.fileURL = newURL
                model.archiveMoved(to: newURL)
            }
            self.scheduleExternalReload()
        }
    }

    override func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
        DispatchQueue.main.async { [weak self] in self?.scheduleExternalReload() }
    }

    private func scheduleExternalReload() {
        // While a nested archive is shown, the document's file is not displayed.
        guard AppSettings.autoRefresh, let model, !model.isBusy, !model.isNested else { return }
        reloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak model] in
            // While a nested archive is shown, the document's file is not displayed.
        guard let model, !model.isBusy, !model.isNested else { return }
            if FileManager.default.fileExists(atPath: model.archiveURL.path) {
                model.reloadIfChangedOnDisk()
            }
        }
        reloadWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }
}

/// Every way of opening a file (Finder, File › Open…, Open Recent, Dock) ends up
/// here: checksum files go to the verification report, never to an archive window.
@MainActor
final class ArchiveDocumentController: NSDocumentController {
    /// Console: subsystem com.marekkijo.SevenZipManager, category "open".
    nonisolated static let log = Logger(subsystem: "com.marekkijo.SevenZipManager", category: "open")

    /// True while handling an "open documents" Apple event (Finder, Dock, `open`), as
    /// opposed to the app's own Open panel, Open Recent or the Finder menu's URL commands.
    private static var isOpenDocumentsEvent: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventClass == AEEventClass(kCoreEventClass) && event.eventID == AEEventID(kAEOpenDocuments)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        Self.log.notice("Open \(url.path, privacy: .private)")
        AppDelegate.shared?.openedFiles = true
        if FinderMenuSettings.isChecksumFile(url), SevenZipEngine.openType(for: url) == nil {
            AppDelegate.shared?.verifyChecksumFiles([url])
            completionHandler(nil, false, nil)
            return
        }
        // Lite: RAR needs a tool the user installs; explain instead of a cryptic error.
        if RarHelp.needsTool(for: url) {
            RarHelp.showMissingAlert(for: url, window: nil)
            completionHandler(nil, false, nil)
            return
        }
        // Opened from Finder (double-click, Open With, Dock): extract instead if the user chose so.
        // File › Open…, Open Recent and the Finder menu's "Open archive" always show the archive.
        if displayDocument, AppSettings.doubleClickAction != .browse, Self.isOpenDocumentsEvent {
            Self.log.notice("Extracting on double-click (\(AppSettings.doubleClickAction.rawValue, privacy: .public))")
            AppDelegate.shared?.extractOnDoubleClick(url)
            completionHandler(nil, false, nil)
            return
        }
        if displayDocument, let open = document(for: url) as? ArchiveDocument {
            if let wc = open.windowControllers.first as? ArchiveWindowController {
                // Already open: bring its window forward, even when minimized, hidden or off screen.
                Self.log.notice("Already open, showing its window")
                if NSApp.isHidden { NSApp.unhide(nil) }
                wc.bringToFront()
                NSApp.activate()
                completionHandler(open, true, nil)
                return
            }
            // A document left without a window would swallow every later open of the file.
            Self.log.error("Open document without a window, opening it again")
            open.close()
        }
        super.openDocument(withContentsOf: url, display: displayDocument) { doc, wasOpen, error in
            if let error {
                Self.log.error("Open failed: \(error.localizedDescription, privacy: .public)")
            } else if displayDocument, let doc {
                if doc.windowControllers.isEmpty { Self.log.error("Opened without a window") }
                NSApp.activate()
            }
            completionHandler(doc, wasOpen, error)
        }
    }
}
