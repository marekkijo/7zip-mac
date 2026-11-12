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
        guard let (action, tok, paths) = FinderMenuSettings.parse(url) else { return }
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
        case .addTo7z, .addToZip, .email7z, .emailZip:
            let format: ArchiveFormat = (action == .addTo7z || action == .email7z) ? .sevenZip : .zip
            let email = action == .email7z || action == .emailZip
            Task { await quickAdd(files, format: format, email: email, engine: engine) }
        case .checksumCRC32, .checksumCRC64, .checksumSHA1, .checksumSHA256, .checksumAll:
            Task { await showChecksums(files, method: action.hashMethod ?? "CRC32", engine: engine) }
        }
    }

    // MARK: Extract

    private static func extract(_ archives: [URL], engine: SevenZipEngine, toSubfolder: Bool) async {
        for archive in archives {
            var password: String?
            do {
                try await OperationController.run(title: String(localized: "Extracting \(archive.lastPathComponent)…"), parent: nil) { c in
                    let parent = archive.deletingLastPathComponent()
                    var dest = parent
                    var eliminateRoot = false
                    if toSubfolder {
                        let base = AppSettings.archiveBaseName(archive)
                        dest = parent.appendingPathComponent(base, isDirectory: true)
                        // Eliminate duplication of root folder ("foo.zip" containing only "foo/").
                        if AppSettings.eliminateDuplicateRoot {
                            let listing = try await retryingPassword(c, &password) { pw in
                                try await engine.list(archive: archive, password: pw, job: c.job)
                            }
                            eliminateRoot = listing.singleRootFolderName == base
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
                            _ = try await retryingPassword(c, &password) { pw in
                                try await engine.extract(archive: archive, to: staging, pathMode: .fullPaths,
                                                         overwrite: .overwrite, password: pw, job: c.job)
                            }
                            try FileManager.default.moveItem(at: staging.appendingPathComponent(folder.lastPathComponent), to: unique)
                        } else {
                            _ = try await retryingPassword(c, &password) { pw in
                                try await engine.extract(archive: archive, to: unique, pathMode: .fullPaths,
                                                         overwrite: .ask, password: pw, job: c.job)
                            }
                        }
                        return
                    }
                    let target = eliminateRoot ? parent : dest
                    _ = try await retryingPassword(c, &password) { pw in
                        try await engine.extract(archive: archive, to: target, pathMode: .fullPaths,
                                                 overwrite: .ask, password: pw, job: c.job)
                    }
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

    private static func test(_ archives: [URL], engine: SevenZipEngine) async {
        var report: [String] = []
        var failed = false
        for archive in archives {
            var password: String?
            do {
                let r = try await OperationController.run(title: String(localized: "Testing \(archive.lastPathComponent)…"), parent: nil) { c in
                    try await retryingPassword(c, &password) { pw in
                        try await engine.test(archive: archive, password: pw, job: c.job)
                    }
                }
                let stats = r.output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { l in ["Files:", "Size:", "Compressed:"].contains { l.hasPrefix($0) } }
                report.append("✓ \(archive.lastPathComponent)" + (stats.isEmpty ? "" : "\n   " + stats.joined(separator: ", ")))
            } catch SevenZipError.cancelled {
                return
            } catch {
                failed = true
                report.append("✗ \(archive.lastPathComponent)\n   \(error.localizedDescription)")
            }
        }
        let alert = NSAlert()
        alert.alertStyle = failed ? .warning : .informational
        alert.messageText = failed ? String(localized: "Errors were found") : String(localized: "There are no errors")
        alert.informativeText = report.joined(separator: "\n")
        alert.runModal()
    }

    // MARK: Add

    static func quickArchiveURL(for files: [URL], format: ArchiveFormat) -> URL {
        let parent = files[0].deletingLastPathComponent()
        var base: String
        if files.count == 1 {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: files[0].path, isDirectory: &isDir)
            base = isDir.boolValue ? files[0].lastPathComponent : files[0].deletingPathExtension().lastPathComponent
        } else {
            base = parent.lastPathComponent.isEmpty ? "Archive" : parent.lastPathComponent
        }
        if base.isEmpty { base = "Archive" }
        return parent.appendingPathComponent(base + "." + format.fileExtension)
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

        let archive: URL
        if email {
            archive = AppSettings.makeTempDirectory().appendingPathComponent(quickArchiveURL(for: files, format: format).lastPathComponent)
        } else {
            archive = quickArchiveURL(for: files, format: format)
        }
        do {
            let result = try await OperationController.run(title: String(localized: "Compressing \(archive.lastPathComponent)…"), parent: nil) { c in
                try await engine.add(files: files, to: archive, options: options, job: c.job)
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

    /// Calculates checksums of files on disk with `7zz h` and shows them in a
    /// window (Name | Hash | Size). `method`: CRC32, CRC64, SHA1, SHA256 or "*".
    static func showChecksums(_ files: [URL], method: String, engine: SevenZipEngine,
                              parent: NSWindow? = nil, sourceName: String? = nil) async {
        do {
            let report = try await OperationController.run(
                title: method == "*" ? String(localized: "Calculating checksums…")
                                     : String(localized: "Calculating \(ChecksumMethod.displayName(method))…"),
                parent: parent) { c in
                try await engine.hash(files: files, method: method, job: c.job)
            }
            let view = ChecksumView(report: report)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            let what = method == "*" ? String(localized: "Checksums") : ChecksumMethod.displayName(method)
            w.title = sourceName.map { "\(what) — \($0)" } ?? what
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            let rows = report.lines.reduce(0) { $0 + max(1, $1.hashes.count) }
            w.setContentSize(NSSize(width: 900, height: min(620, 200 + CGFloat(rows) * 24)))
            w.center()
            w.makeKeyAndOrderFront(nil)
            checksumWindows.insert(w)
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                Task { @MainActor in checksumWindows.remove(w) }
            }
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot calculate checksum"), window: nil)
        }
    }
}

/// One row of the checksum table: a file and one of its hashes.
struct ChecksumRow: Identifiable, Hashable {
    let id: Int
    let name: String
    let method: String
    let hash: String
    let size: UInt64?
}

struct ChecksumView: View {
    let report: HashReport
    let rows: [ChecksumRow]
    let showsMethod: Bool
    @State private var selection = Set<ChecksumRow.ID>()

    init(report: HashReport) {
        self.report = report
        var rows: [ChecksumRow] = []
        for line in report.lines {
            for (i, hash) in line.hashes.enumerated() {
                let method = i < report.hashNames.count ? report.hashNames[i] : report.method
                rows.append(ChecksumRow(id: rows.count, name: line.path, method: method, hash: hash, size: line.size))
            }
        }
        self.rows = rows
        showsMethod = Set(rows.map(\.method)).count > 1
    }

    private func line(_ r: ChecksumRow) -> String {
        showsMethod ? "\(r.method)  \(r.hash)  \(r.name)" : "\(r.hash)  \(r.name)"
    }

    private func copy(_ ids: Set<ChecksumRow.ID>, hashOnly: Bool) {
        let chosen = rows.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let text = chosen.map { hashOnly ? $0.hash : line($0) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private var allText: String {
        var lines = rows.map(line)
        if !report.summary.isEmpty { lines += [""] + report.summary }
        return lines.joined(separator: "\n")
    }

    private var nameColumn: some TableColumnContent<ChecksumRow, Never> {
        TableColumn("Name") { (r: ChecksumRow) in
            Text(r.name).lineLimit(1).truncationMode(.middle).help(r.name)
        }
        .width(min: 120, ideal: 220)
    }

    private func hashColumn(_ title: String) -> some TableColumnContent<ChecksumRow, Never> {
        TableColumn(title) { (r: ChecksumRow) in
            Text(r.hash)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(r.hash)
        }
        .width(min: 160, ideal: 520)
    }

    private var sizeColumn: some TableColumnContent<ChecksumRow, Never> {
        TableColumn("Size") { (r: ChecksumRow) in
            Text(r.size.map { NumberFormatter.localizedString(from: NSNumber(value: $0), number: .decimal) } ?? "")
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 50, ideal: 80)
    }

    @ViewBuilder private var table: some View {
        if showsMethod {
            Table(rows, selection: $selection) {
                nameColumn
                TableColumn("Method") { (r: ChecksumRow) in Text(r.method).lineLimit(1) }
                    .width(min: 60, ideal: 80)
                hashColumn(String(localized: "Hash"))
                sizeColumn
            }
        } else {
            Table(rows, selection: $selection) {
                nameColumn
                hashColumn(String(localized: "Hash"))
                sizeColumn
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            table
            .contextMenu(forSelectionType: ChecksumRow.ID.self) { ids in
                Button("Copy Hash") { copy(ids, hashOnly: true) }
                Button("Copy Line") { copy(ids, hashOnly: false) }
            }
            .onCopyCommand {
                let chosen = rows.filter { selection.contains($0.id) }
                let text = chosen.map { rows.count == 1 || chosen.count == 1 ? $0.hash : line($0) }.joined(separator: "\n")
                return [NSItemProvider(object: text as NSString)]
            }
            if !report.summary.isEmpty {
                Text(report.summary.joined(separator: "\n"))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("Select rows and press ⌘C to copy the hash.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(allText, forType: .string)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 900, minHeight: 240, idealHeight: 360)
    }
}
