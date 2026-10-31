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
            NSLog("7-Zip Manager: ignoring %@ with an invalid token", url.scheme ?? "")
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
            Task { await checksum(files, method: action.hashMethod ?? "CRC32", engine: engine) }
        }
    }

    // MARK: Extract

    private static func extract(_ archives: [URL], engine: SevenZipEngine, toSubfolder: Bool) async {
        for archive in archives {
            var password: String?
            do {
                try await OperationController.run(title: "Extracting \(archive.lastPathComponent)…", parent: nil) { c in
                    var dest = archive.deletingLastPathComponent()
                    if toSubfolder {
                        let base = AppSettings.archiveBaseName(archive)
                        dest = dest.appendingPathComponent(base, isDirectory: true)
                        // Eliminate duplication of root folder ("foo.zip" containing only "foo/").
                        if AppSettings.eliminateDuplicateRoot {
                            let listing = try await retryingPassword(c, &password) { pw in
                                try await engine.list(archive: archive, password: pw, job: c.job)
                            }
                            if listing.singleRootFolderName == base { dest = dest.deletingLastPathComponent() }
                        }
                    }
                    let target = dest
                    _ = try await retryingPassword(c, &password) { pw in
                        try await engine.extract(archive: archive, to: target, pathMode: .fullPaths,
                                                 overwrite: .ask, password: pw, job: c.job)
                    }
                }
            } catch {
                Prompts.showError(error, title: "Cannot extract \(archive.lastPathComponent)", window: nil)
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
                c.passwordPromptMessage = "Wrong password. Enter password"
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
                let r = try await OperationController.run(title: "Testing \(archive.lastPathComponent)…", parent: nil) { c in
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
        alert.messageText = failed ? "Errors were found" : "There are no errors"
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
            let result = try await OperationController.run(title: "Compressing \(archive.lastPathComponent)…", parent: nil) { c in
                try await engine.add(files: files, to: archive, options: options, job: c.job)
            }
            if result.hasWarnings {
                Prompts.showError(SevenZipError.failed(code: 1, message: ArchiveViewModel.summary(result)),
                                  title: "Compression finished with warnings", window: nil)
            }
            if email {
                if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [archive]) {
                    service.perform(withItems: [archive])
                } else {
                    Prompts.showError(SevenZipError.failed(code: 0, message: "No email app is configured."),
                                      title: "Cannot compose email", window: nil)
                    NSWorkspace.shared.activateFileViewerSelecting([archive])
                }
            }
        } catch {
            Prompts.showError(error, title: "Cannot create \(archive.lastPathComponent)", window: nil)
        }
    }

    // MARK: Checksums

    private static var checksumWindows: Set<NSWindow> = []

    private static func checksum(_ files: [URL], method: String, engine: SevenZipEngine) async {
        do {
            let report = try await OperationController.run(title: "Calculating \(method == "*" ? "checksums" : method)…", parent: nil) { c in
                try await engine.hash(files: files, method: method, job: c.job)
            }
            let view = ChecksumView(report: report)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Checksum: \(method == "*" ? "all" : method)"
            w.styleMask = [.titled, .closable, .resizable]
            w.isReleasedWhenClosed = false
            w.center()
            w.makeKeyAndOrderFront(nil)
            checksumWindows.insert(w)
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                Task { @MainActor in checksumWindows.remove(w) }
            }
        } catch {
            Prompts.showError(error, title: "Cannot calculate checksum", window: nil)
        }
    }
}

struct ChecksumView: View {
    let report: HashReport

    private var text: String {
        var lines = report.lines.map { l in
            l.hashes.joined(separator: "  ") + "  " + l.path
        }
        if !report.summary.isEmpty { lines += [""] + report.summary }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 200)
    }
}
