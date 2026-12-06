// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import SevenZipKit

/// Executes commands sent by the Finder extension (sevenzipmanager:// URLs).
@MainActor
enum QuickActions {
    /// Random token the extension must echo back, so other apps or web pages
    /// cannot trigger actions through the URL scheme.
    static var token: String {
        let d = UserDefaults.standard
        if let t = d.string(forKey: FinderMenuSettings.tokenKey), !t.isEmpty { return t }
        let t = UUID().uuidString
        d.set(t, forKey: FinderMenuSettings.tokenKey)
        return t
    }

    static func handle(_ url: URL) {
        guard let (action, tok, paths, type) = FinderMenuSettings.parse(url) else { return }
        guard tok == token else {
            NSLog("7-Zip: ignoring %@ with an invalid token", url.scheme ?? "")
            return
        }
        let files = paths.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty, let engine = try? SevenZipEngine.located() else {
            AppDelegate.shared?.showWelcome()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        switch action {
        case .open:
            files.forEach { AppDelegate.shared?.openArchive($0) }
        case .openAs:
            files.forEach { AppDelegate.shared?.openArchive($0, type: type ?? "*") }
        case .extractFiles:
            for f in files { AppDelegate.shared?.openArchive(f, thenExtract: true) }
        case .extractHere:
            Task { await extract(files, engine: engine, toSubfolder: false) }
        case .extractToFolder:
            Task { await extract(files, engine: engine, toSubfolder: true) }
        case .test:
            Task { await test(files, engine: engine) }
        case .addToArchive:
            AppDelegate.shared?.showAddDialog(files: files)
        case .emailArchive:
            AppDelegate.shared?.showAddDialog(files: files, email: true)
        case .addTo7z, .addToZip, .email7z, .emailZip:
            let format: ArchiveFormat = (action == .addTo7z || action == .email7z) ? .sevenZip : .zip
            let email = action == .email7z || action == .emailZip
            Task { await quickAdd(files, format: format, email: email, engine: engine) }
        case .checksumFile, .checksumFileSHA1, .checksumFileSHA512, .checksumFileMD5:
            Task { await writeChecksumFile(files, extension: action.checksumFileExtension ?? "sha256", engine: engine) }
        case .testChecksum:
            Task { await ChecksumVerify.verify(files.filter(FinderMenuSettings.isChecksumFile), engine: engine) }
        default:
            if let method = action.hashMethod {
                Task { await showChecksums(files, method: method, engine: engine) }
            }
        }
    }

    // MARK: Extract

    private static func extract(_ archives: [URL], engine: SevenZipEngine, toSubfolder: Bool) async {
        for archive in archives {
            var password: String?
            do {
                let result = try await OperationController.run(title: String(localized: "Extracting \(archive.lastPathComponent)…"),
                                                               parent: nil, kind: .extracting, path: archive.path) { c in
                    var listing = try? await engine.list(archive: archive)
                    if let l = listing { c.setTotals(.ofListing(l)) }
                    let parent = archive.deletingLastPathComponent()
                    var dest = parent
                    var eliminateRoot = false
                    if toSubfolder {
                        let base = FinderMenuSettings.archiveBaseName(archive)
                        dest = parent.appendingPathComponent(base, isDirectory: true)
                        // Eliminate duplication of root folder ("foo.zip" containing only "foo/").
                        if AppSettings.eliminateDuplicateRoot {
                            let l = try await retryingPassword(c, &password) { pw in
                                try await engine.list(archive: archive, password: pw, job: c.job)
                            }
                            listing = l
                            eliminateRoot = l.singleRootFolderName == base
                        }
                    }
                    let folder = dest
                    if toSubfolder && AppSettings.extractToFolderUnique {
                        // Archive Utility style: never merge into an existing folder, use "name 2".
                        let unique = AppSettings.uniqueURL(folder)
                        if eliminateRoot {
                            // Extract next to it, then rename the archive's own root folder.
                            let staging = parent.appendingPathComponent(".7zm-staging-\(UUID().uuidString)", isDirectory: true)
                            defer { try? FileManager.default.removeItem(at: staging) }
                            let r = try await retryingPassword(c, &password) { pw in
                                try await engine.extract(archive: archive, to: staging, pathMode: .fullPaths,
                                                         overwrite: .overwrite, password: pw, job: c.job)
                            }
                            try FileManager.default.moveItem(at: staging.appendingPathComponent(folder.lastPathComponent), to: unique)
                            Quarantine.propagateRecursively(from: archive, to: unique)
                            return r
                        } else {
                            let snapshot = await Quarantine.snapshot(for: archive, of: unique, names: nil)
                            let r = try await retryingPassword(c, &password) { pw in
                                try await engine.extract(archive: archive, to: unique, pathMode: .fullPaths,
                                                         overwrite: .ask, password: pw, job: c.job)
                            }
                            await Quarantine.propagate(from: archive, since: snapshot)
                            return r
                        }
                    }
                    let target = eliminateRoot ? parent : dest
                    let snapshot = await Quarantine.snapshot(for: archive, of: target,
                                                             names: listing.map { Set($0.root.children.map(\.name)) })
                    let r = try await retryingPassword(c, &password) { pw in
                        try await engine.extract(archive: archive, to: target, pathMode: .fullPaths,
                                                 overwrite: .ask, password: pw, job: c.job)
                    }
                    await Quarantine.propagate(from: archive, since: snapshot)
                    return r
                }
                if result.hasWarnings { ArchiveViewModel.showWarnings(ArchiveViewModel.summary(result), window: nil) }
                if result.exitCode == 0, await DeleteAfterExtraction.offer(archive, window: nil) {
                    NSDocumentController.shared.document(for: archive)?.close()
                }
            } catch {
                Prompts.showError(error, title: String(localized: "Cannot extract \(archive.lastPathComponent)"), window: nil)
            }
        }
    }

    /// Runs `body`, re-asking for the password after a wrong one. Keeps the entered password.
    private static func retryingPassword<T>(_ c: OperationController, _ password: inout String?,
                                            _ body: (String?) async throws -> T) async throws -> T {
        while true {
            do {
                let r = try await body(password)
                if password == nil { password = c.enteredPassword }
                return r
            } catch SevenZipError.wrongPassword {
                c.passwordPromptMessage = String(localized: "Wrong password. Enter password")
                guard let pw = await c.askPassword() else { throw SevenZipError.cancelled }
                password = pw
            }
        }
    }

    // MARK: Test

    /// Tests archives (or checksum files) like Windows 7-Zip: one progress window;
    /// no errors → the "Testing" dialog, errors → the list in the progress window.
    static func test(_ archives: [URL], engine: SevenZipEngine) async {
        let path = archives.count == 1 ? archives[0].path : archives[0].deletingLastPathComponent().path
        do {
            try await OperationController.run(title: String(localized: "Testing…"), parent: nil, kind: .testing, path: path) { c in
                var results: [ArchiveTestResult] = []
                var totals = ProgressTotals(bytes: 0, files: 0, packedBytes: 0)
                for a in archives {
                    if let l = try? await engine.list(archive: a) {
                        let t = ProgressTotals.ofListing(l)
                        totals.bytes! += t.bytes ?? 0
                        totals.files! += t.files ?? 0
                        totals.packedBytes! += t.packedBytes ?? 0
                    }
                }
                c.setTotals(totals)
                for a in archives {
                    var password: String?
                    let r = try await retryingPassword(c, &password) { pw in
                        try await engine.testReport(archive: a, password: pw, job: c.job)
                    }
                    results.append(r)
                }
                if results.allSatisfy(\.isOK) {
                    TestResultWindow.show(results, parent: nil)
                } else {
                    let (lines, count) = TestResultWindow.errorLines(results)
                    await c.showErrors(lines, count: count)
                }
            }
        } catch SevenZipError.cancelled {
        } catch {
            Prompts.showError(error, title: String(localized: "Test failed"), window: nil)
        }
    }

    // MARK: Add

    /// "name.7z" next to the files, or "name_2.7z", … when it exists (as in Windows 7-Zip).
    static func quickArchiveURL(for files: [URL], format: ArchiveFormat) -> URL {
        let parent = files[0].deletingLastPathComponent()
        let base = FinderMenuSettings.addBaseName(files)
        return parent.appendingPathComponent(
            FinderMenuSettings.uniqueArchiveName(base: base, ext: format.fileExtension, in: parent))
    }

    private static func quickAdd(_ files: [URL], format: ArchiveFormat, email: Bool, engine: SevenZipEngine) async {
        var options = AppSettings.lastAddOptions(for: format)
        // Quick commands never delete sources, split, or reuse dangerous switches.
        options.deleteAfterCompression = false
        options.volumeSize = nil
        options.password = nil
        options.encryptFileNames = false
        options.updateMode = .addAndReplace
        options.pathMode = .relative
        options.excludedJunk = AppSettings.excludedJunk

        // "Add to name.7z" never targets an existing file (name_2.7z, …), so it can't be a source.
        let archive: URL
        if email {
            archive = AppSettings.makeMailDirectory().appendingPathComponent(quickArchiveURL(for: files, format: format).lastPathComponent)
        } else {
            archive = quickArchiveURL(for: files, format: format)
        }
        do {
            let result = try await OperationController.run(title: String(localized: "Compressing \(archive.lastPathComponent)…"), parent: nil,
                                                           kind: .compressing, path: archive.path) { c in
                c.setTotals(await Task.detached { ProgressTotals.ofFiles(files, output: archive) }.value)
                return try await engine.add(files: files, to: archive, options: options, job: c.job)
            }
            if result.hasWarnings {
                Prompts.showError(SevenZipError.failed(code: 1, message: ArchiveViewModel.summary(result)),
                                  title: String(localized: "Compression finished with warnings"), window: nil)
            }
            if email {
                if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [archive]) {
                    service.perform(withItems: [archive])
                } else {
                    Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "No email app is configured.")),
                                      title: String(localized: "Cannot compose email"), window: nil)
                    NSWorkspace.shared.activateFileViewerSelecting([archive])
                }
            }
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot create \(archive.lastPathComponent)"), window: nil)
        }
    }

    // MARK: Checksums

    private static var checksumWindows: Set<NSWindow> = []

    /// Keeps `w` alive until it closes.
    static func retain(_ w: NSWindow) {
        checksumWindows.insert(w)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            Task { @MainActor in checksumWindows.remove(w) }
        }
    }

    /// Calculates checksums with `7zz h` and shows them like Windows 7-Zip's
    /// "Checksum information" window. `method`: CRC32, SHA256, … or "*".
    static func showChecksums(_ files: [URL], method: String, engine: SevenZipEngine,
                              parent: NSWindow? = nil, sourceName: String? = nil, base: URL? = nil) async {
        do {
            let report = try await OperationController.run(
                title: String(localized: "Checksum calculating…"), parent: parent) { c in
                try await engine.hash(files: files, method: method, base: base, job: c.job)
            }
            var w: NSWindow!
            let view = ChecksumView(report: report, singleName: files.count == 1 ? files[0].lastPathComponent : nil) { w.close() }
            w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = String(localized: "Checksum information")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 760, height: min(560, 150 + CGFloat(report.summaryRows.count + 3) * 24)))
            w.center()
            w.makeKeyAndOrderFront(nil)
            retain(w)
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot calculate checksum"), window: nil)
        }
    }

    /// "SHA-256 -> name.sha256" (also .sha1, .sha512, .md5): writes a checksum file
    /// next to the files; 7zz takes the hash method from the extension.
    static func writeChecksumFile(_ files: [URL], extension ext: String, engine: SevenZipEngine) async {
        let folder = files[0].deletingLastPathComponent()
        let name = files.count == 1 ? files[0].lastPathComponent : FinderMenuSettings.addBaseName(files)
        let out = folder.appendingPathComponent(name + "." + ext)
        do {
            try? FileManager.default.removeItem(at: out)
            _ = try await OperationController.run(title: String(localized: "Checksum calculating…"), parent: nil) { c in
                try await engine.writeChecksumFile(files: files, to: out, job: c.job)
            }
            NSWorkspace.shared.activateFileViewerSelecting([out])
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot calculate checksum"), window: nil)
        }
    }
}

/// "<n> bytes : 246 KiB", as in 7-Zip.
enum ByteText {
    static func describe(_ size: UInt64) -> String {
        let units = ["KiB", "MiB", "GiB", "TiB"]
        var value = size, unit = ""
        for u in units {
            guard value >= (unit.isEmpty ? 1024 : 10 * 1024) else { break }
            value /= 1024
            unit = u
        }
        return unit.isEmpty ? String(localized: "\(size) bytes") : String(localized: "\(size) bytes : \(value) \(unit)")
    }
}

/// One row of "Checksum information": label and value.
struct ChecksumRow: Identifiable, Hashable {
    let id: Int
    let name: String
    let value: String
}

/// Windows 7-Zip's "Checksum information" window: a Name | Value list (Files,
/// Size, then "<ALG> checksum for data" / "… for data and names").
struct ChecksumView: View {
    let rows: [ChecksumRow]
    var onClose: () -> Void
    @State private var selection = Set<ChecksumRow.ID>()

    init(report: HashReport, singleName: String? = nil, onClose: @escaping () -> Void) {
        var r: [(String, String)] = []
        if let singleName { r.append((String(localized: "Name"), singleName)) }
        r.append((String(localized: "Files"), "\(report.fileCount)"))
        r.append((String(localized: "Size"), ByteText.describe(report.totalSize)))
        r += report.summaryRows.map { ($0.label, $0.value) }
        rows = r.enumerated().map { ChecksumRow(id: $0.offset, name: $0.element.0, value: $0.element.1) }
        self.onClose = onClose
    }

    private func text(_ ids: Set<ChecksumRow.ID>) -> String {
        let chosen = rows.filter { ids.contains($0.id) }
        return chosen.count == 1 ? chosen[0].value : chosen.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(rows, selection: $selection) {
                TableColumn("Name") { (r: ChecksumRow) in Text(r.name).lineLimit(1) }
                    .width(min: 120, ideal: 230)
                TableColumn("Value") { (r: ChecksumRow) in
                    Text(r.value)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(r.value)
                }
                .width(min: 160, ideal: 500)
            }
            .contextMenu(forSelectionType: ChecksumRow.ID.self) { ids in
                Button("Copy") { copy(text(ids)) }
            } primaryAction: { ids in
                for r in rows where ids.contains(r.id) { ChecksumValueWindow.show(r) }
            }
            .onCopyCommand { [NSItemProvider(object: text(selection) as NSString)] }
            HStack {
                Button("Copy All") { copy(rows.map { "\($0.name): \($0.value)" }.joined(separator: "\n")) }
                Spacer()
                Button("Cancel") { onClose() }.keyboardShortcut(.cancelAction)
                Button("OK") { onClose() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 480, idealWidth: 760, minHeight: 220, idealHeight: 360)
    }
}

/// Double-click on a checksum row: the full value, word-wrapped and selectable.
enum ChecksumValueWindow {
    @MainActor static func show(_ row: ChecksumRow) {
        var w: NSWindow!
        let view = VStack(alignment: .leading, spacing: 12) {
            Text(row.value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(row.value, forType: .string)
                }
                Button("OK") { w.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 420)
        w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = row.name
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        QuickActions.retain(w)
    }
}
