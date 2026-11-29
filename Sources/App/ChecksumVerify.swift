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
                ChecksumReportWindow.show(checksumFile: file, rows: rows)
            } catch SevenZipError.cancelled {
            } catch {
                Prompts.showError(error, title: String(localized: "Test failed"), window: nil)
            }
        }
    }
}

/// The verification report: one row per listed file. All OK: "OK" and "Open
/// Archive" (the first listed archive); otherwise only "Close".
enum ChecksumReportWindow {
    @MainActor static func show(checksumFile: URL, rows: [ChecksumVerify.Entry]) {
        let problems = rows.filter { $0.status != .ok }.count
        let archive = rows.first { $0.status == .ok && FinderMenuSettings.isArchive($0.url) }?.url
        var w: NSWindow!
        let view = ChecksumReportView(checksumFile: checksumFile, rows: rows, problems: problems, archive: archive,
                                      onClose: { w.close() },
                                      onOpenArchive: {
                                          w.close()
                                          if let archive { AppDelegate.shared?.openArchive(archive) }
                                      })
        w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = checksumFile.lastPathComponent
        w.styleMask = [.titled, .closable, .resizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if problems > 0 { NSApp.requestUserAttention(.informationalRequest) }
        QuickActions.retain(w)
    }
}

struct ChecksumReportView: View {
    let checksumFile: URL
    let rows: [ChecksumVerify.Entry]
    let problems: Int
    let archive: URL?
    var onClose: () -> Void
    var onOpenArchive: () -> Void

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
                }
            }
            .frame(minHeight: 120)
            HStack {
                Spacer()
                if problems == 0 {
                    Button("OK", action: onClose).keyboardShortcut(.cancelAction)
                    Button("Open Archive", action: onOpenArchive)
                        .keyboardShortcut(.defaultAction)
                        .disabled(archive == nil)
                } else {
                    Button("Close", action: onClose).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 260, idealHeight: CGFloat(min(520, 200 + rows.count * 26)))
    }
}
