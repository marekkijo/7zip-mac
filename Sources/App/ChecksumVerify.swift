import AppKit
import SwiftUI
import SevenZipKit

/// Double-clicked checksum file (.sha256, .sha1, .sha512, .md5): checks the files
/// it lists and shows a report. Nothing is extracted.
@MainActor
enum ChecksumVerify {
    enum Status: Equatable {
        case ok, mismatch, missing, error(String)

        var title: String {
            switch self {
            case .ok: return String(localized: "OK")
            case .mismatch: return String(localized: "Checksum does not match")
            case .missing: return String(localized: "File not found")
            case .error(let m): return m
            }
        }
    }

    struct Entry: Identifiable {
        let id: Int
        let name: String
        let url: URL
        var status: Status
    }

    /// "hash  name" / "hash *name" lines (the format 7-Zip and sha256sum write).
    static func entries(of checksumFile: URL) -> [(name: String, url: URL)] {
        guard let text = try? String(contentsOf: checksumFile, encoding: .utf8) else { return [] }
        let folder = checksumFile.deletingLastPathComponent()
        var result: [(String, URL)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let space = line.firstIndex(of: " ") else { continue }
            let hash = line[..<space]
            guard hash.count >= 8, hash.allSatisfy(\.isHexDigit) else { continue }
            var name = line[line.index(after: space)...].drop { $0 == " " }
            if name.first == "*" { name = name.dropFirst() }
            guard !name.isEmpty else { continue }
            let n = String(name)
            let url = n.hasPrefix("/") ? URL(fileURLWithPath: n) : folder.appendingPathComponent(n)
            result.append((n, url.standardizedFileURL))
        }
        return result
    }

    /// Per-file results from 7-Zip's test messages.
    static func classify(_ files: [(name: String, url: URL)], result: ArchiveTestResult) -> [Entry] {
        let messages = result.errors + result.warnings
        return files.enumerated().map { i, f in
            var status = Status.ok
            if !FileManager.default.fileExists(atPath: f.url.path) {
                status = .missing
            } else if let m = messages.first(where: { $0.hasSuffix(": " + f.name) || $0.hasSuffix(f.url.path) || $0.hasSuffix("/" + f.name) }) {
                status = m.lowercased().contains("crc") ? .mismatch : .error(m)
            }
            return Entry(id: i, name: f.name, url: f.url, status: status)
        }
    }

    static func verify(_ files: [URL], engine: SevenZipEngine) async {
        for file in files {
            do {
                let result = try await OperationController.run(title: String(localized: "Testing…"), parent: nil,
                                                               kind: .testing, path: file.path) { c in
                    try await engine.testReport(archive: file, job: c.job)
                }
                let listed = entries(of: file)
                var rows = classify(listed, result: result)
                // Problems 7-Zip reports that match no listed file (e.g. an unreadable checksum file).
                if rows.isEmpty || (!result.isOK && rows.allSatisfy { $0.status == .ok }) {
                    let extra = result.errors.isEmpty && !result.isOK ? [String(localized: "The checksum file could not be checked.")] : result.errors
                    rows += extra.enumerated().map { Entry(id: rows.count + $0.offset, name: file.lastPathComponent, url: file, status: .error($0.element)) }
                }
                NSDocumentController.shared.noteNewRecentDocumentURL(file)
                ChecksumReportWindow.show(checksumFile: file, rows: rows)
            } catch SevenZipError.cancelled {
            } catch {
                Prompts.showError(error, title: String(localized: "Test failed"), window: nil)
            }
        }
    }
}

/// The verification report: one row per listed file. "Open Archive" is offered
/// only for verified files that are archives: one → a bottom button; several →
/// a button on each row and "Open Archives" at the bottom. An archive whose
/// checksum does not match gets an orange "Open Anyway" on its row;
/// missing files get nothing. The window width is remembered between openings.
enum ChecksumReportWindow {
    private static let widthKey = "ChecksumReportWidth"

    @MainActor static func show(checksumFile: URL, rows: [ChecksumVerify.Entry]) {
        var w: NSWindow!
        let view = ChecksumReportView(checksumFile: checksumFile, rows: rows,
                                      onClose: { w.close() },
                                      onOpen: { urls in
                                          w.close()
                                          urls.forEach { AppDelegate.shared?.openArchive($0) }
                                      })
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.minSize]
        w = NSWindow(contentViewController: hosting)
        w.title = checksumFile.lastPathComponent
        w.styleMask = [.titled, .closable, .resizable]
        w.isReleasedWhenClosed = false
        // Width is remembered; height always fits the rows (the list scrolls past the cap).
        UserDefaults.standard.removeObject(forKey: "ChecksumReportSize")  // old width + height
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let missing = rows.filter { $0.status == .missing }.count
        let hint: CGFloat = !rows.isEmpty && missing * 2 >= rows.count ? 44 : 0
        let saved = UserDefaults.standard.double(forKey: widthKey)
        let width = min(max(saved > 0 ? saved : 600, 520), visible.width)
        let height = min(max(CGFloat(min(520, 220 + rows.count * 26)) + hint, 260), visible.height - 40)
        w.setContentSize(NSSize(width: width, height: height))
        w.center()
        let window = w!
        var tokens: [NSObjectProtocol] = []
        let save: (Notification) -> Void = { _ in
            UserDefaults.standard.set(Double(window.contentLayoutRect.width), forKey: widthKey)
        }
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification,
                                                             object: window, queue: .main, using: save))
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                             object: window, queue: .main) { n in
            save(n)
            tokens.forEach(NotificationCenter.default.removeObserver)
        })
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if view.problems > 0 { NSApp.requestUserAttention(.informationalRequest) }
        QuickActions.retain(w)
    }
}

struct ChecksumReportView: View {
    let checksumFile: URL
    let rows: [ChecksumVerify.Entry]
    var onClose: () -> Void
    var onOpen: ([URL]) -> Void

    var problems: Int { rows.filter { $0.status != .ok }.count }
    private var missing: Int { rows.filter { $0.status == .missing }.count }
    /// Verified files that are archives the app opens.
    private var archives: [URL] { rows.filter { $0.status == .ok && FinderMenuSettings.isArchive($0.url) }.map(\.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: problems == 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(problems == 0 ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(problems == 0 ? String(localized: "All files are OK")
                                       : String(localized: "\(problems) of \(rows.count) files failed"))
                        .font(.headline)
                    Text(checksumFile.path).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            List(rows) { r in
                HStack {
                    Image(systemName: r.status == .ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(r.status == .ok ? .green : .red)
                    Text(r.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(r.status.title).foregroundStyle(r.status == .ok ? Color.secondary : Color.red)
                        .lineLimit(1).truncationMode(.middle)
                    if FinderMenuSettings.isArchive(r.url) {
                        if r.status == .ok && archives.count > 1 {
                            Button("Open Archive") { onOpen([r.url]) }
                                .controlSize(.small)
                                .tint(.accentColor)
                                .buttonStyle(.borderedProminent)
                        } else if r.status == .mismatch {
                            // The file is there but differs from the checksum: allowed, with a warning colour.
                            Button("Open Anyway") { onOpen([r.url]) }
                                .controlSize(.small)
                                .tint(.orange)
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .frame(minHeight: 120)
            // Typical for a checksum file made inside an archive window: the paths
            // are the archive's contents, which are not on disk yet.
            if !rows.isEmpty, missing * 2 >= rows.count {
                Label("Files not found. If this checksum file describes the contents of an archive, extract it here first.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                // Bottom action: only correctly verified archives; none → just OK / Close.
                if archives.isEmpty {
                    Button(problems == 0 ? "OK" : "Close", action: onClose).keyboardShortcut(.defaultAction)
                } else {
                    Button(problems == 0 ? "OK" : "Close", action: onClose).keyboardShortcut(.cancelAction)
                    Button(archives.count == 1 ? "Open Archive" : "Open Archives") { onOpen(archives) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 600, minHeight: 260, idealHeight: CGFloat(min(520, 220 + rows.count * 26)))
    }
}
