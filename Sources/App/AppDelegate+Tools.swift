// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import SevenZipKit

/// View options and Tools.
extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutoRefresh(_:)) { menuItem.state = AppSettings.autoRefresh ? .on : .off }
        return true
    }

    @objc func toggleAutoRefresh(_ sender: Any?) { AppSettings.autoRefresh.toggle() }

    // MARK: Tools

    @objc func runBenchmark(_ sender: Any?) {
        guard let engine = try? SevenZipEngine.located() else { return }
        Task {
            do {
                let r = try await OperationController.run(title: String(localized: "Benchmark"), parent: nil) { c in
                    try await engine.benchmark(job: c.job)
                }
                TextWindow.show(title: String(localized: "Benchmark"), text: r.output)
            } catch SevenZipError.cancelled {
            } catch {
                Prompts.showError(error, title: String(localized: "Benchmark"), window: nil)
            }
        }
    }

    // MARK: Split / Combine

    @objc func splitFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = String(localized: "Split File")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            guard let text = await Prompts.text(String(localized: "Split to volumes, bytes:"), initial: "10M", window: nil),
                  let volume = SplitFiles.parseSize(text), volume > 0 else { return }
            let size = UInt64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let count = max(1, Int((size + volume - 1) / volume))
            guard await Prompts.confirm(String(localized: "Are you sure you want to split file into \(count) volumes?"),
                                        info: file.lastPathComponent, window: nil) else { return }
            do {
                let first = try await Task.detached { try SplitFiles.split(file, volumeSize: volume) }.value
                NSWorkspace.shared.activateFileViewerSelecting([first])
            } catch {
                Prompts.showError(error, title: String(localized: "Split File"), window: nil)
            }
        }
    }

    @objc func combineFiles(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.message = String(localized: "Select only first part of split file")
        guard panel.runModal() == .OK, let first = panel.url else { return }
        guard first.pathExtension == "001" else {
            Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "Select only first part of split file")),
                              title: String(localized: "Combine Files"), window: nil)
            return
        }
        let save = NSSavePanel()
        save.directoryURL = first.deletingLastPathComponent()
        save.nameFieldStringValue = first.deletingPathExtension().lastPathComponent
        save.message = String(localized: "Combine to:")
        guard save.runModal() == .OK, let out = save.url else { return }
        Task {
            do {
                try await Task.detached { try SplitFiles.combine(first: first, to: out) }.value
                NSWorkspace.shared.activateFileViewerSelecting([out])
            } catch {
                Prompts.showError(error, title: String(localized: "Combine Files"), window: nil)
            }
        }
    }
}

/// File › Split file / Combine files (name.001, name.002, …).
enum SplitFiles {
    /// "10M", "650m", "4G", "100000" (bytes); K/M/G = 1024 multiples, as in 7-Zip.
    static func parseSize(_ s: String) -> UInt64? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        guard let last = t.last else { return nil }
        let mult: UInt64
        var num = t
        switch last {
        case "k": mult = 1 << 10; num.removeLast()
        case "m": mult = 1 << 20; num.removeLast()
        case "g": mult = 1 << 30; num.removeLast()
        case "b": mult = 1; num.removeLast()
        default: mult = 1
        }
        return UInt64(num.trimmingCharacters(in: .whitespaces)).map { $0 * mult }
    }

    static func split(_ file: URL, volumeSize: UInt64) throws -> URL {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var index = 1
        var first: URL?
        let chunk = 1 << 20
        while true {
            var written: UInt64 = 0
            var out: FileHandle?
            var outURL: URL?
            while written < volumeSize {
                let data = try input.read(upToCount: Int(min(UInt64(chunk), volumeSize - written))) ?? Data()
                if data.isEmpty { break }
                if out == nil {
                    let u = URL(fileURLWithPath: file.path + String(format: ".%03d", index))
                    guard !FileManager.default.fileExists(atPath: u.path) else {
                        throw SevenZipError.failed(code: 0, message: String(localized: "\(u.lastPathComponent) already exists."))
                    }
                    FileManager.default.createFile(atPath: u.path, contents: nil)
                    out = try FileHandle(forWritingTo: u)
                    outURL = u
                }
                try out?.write(contentsOf: data)
                written += UInt64(data.count)
            }
            try out?.close()
            guard let outURL else { break }
            if first == nil { first = outURL }
            index += 1
            if written < volumeSize { break }
        }
        return first ?? file
    }

    static func combine(first: URL, to out: URL) throws {
        let base = first.deletingPathExtension().path
        guard !FileManager.default.fileExists(atPath: out.path) || (try? FileManager.default.removeItem(at: out)) != nil else {
            throw SevenZipError.failed(code: 0, message: out.path)
        }
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let output = try FileHandle(forWritingTo: out)
        defer { try? output.close() }
        var index = 1
        while true {
            let part = URL(fileURLWithPath: base + String(format: ".%03d", index))
            guard FileManager.default.fileExists(atPath: part.path) else { break }
            let input = try FileHandle(forReadingFrom: part)
            while let data = try input.read(upToCount: 1 << 20), !data.isEmpty { try output.write(contentsOf: data) }
            try input.close()
            index += 1
        }
        if index <= 2 {
            throw SevenZipError.failed(code: 0, message: String(localized: "Cannot find more than one part of split file"))
        }
    }
}

/// A window with selectable monospaced text (Benchmark report).
enum TextWindow {
    @MainActor static func show(title: String, text: String) {
        let view = ScrollView {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(minWidth: 640, minHeight: 380)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        QuickActions.retain(w)
    }
}
