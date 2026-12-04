// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SevenZipKit

/// 7-Zip's "Propagate Zone.Id stream" for macOS: files extracted from a
/// downloaded (quarantined) archive get the archive's com.apple.quarantine
/// attribute, so Gatekeeper checks them like the archive (as Archive Utility does).
enum Quarantine {
    static let attribute = "com.apple.quarantine"

    static let officeExtensions: Set<String> = [
        "doc", "docx", "docm", "dot", "dotx", "dotm", "xls", "xlsx", "xlsm", "xlsb", "xlt", "xltx", "xltm",
        "ppt", "pptx", "pptm", "pps", "ppsx", "ppsm", "pot", "potx", "potm", "rtf", "vsd", "vsdx", "vsdm",
        "mdb", "accdb", "pub", "one", "odt", "ods", "odp",
    ]

    /// The archive's quarantine value, if the setting applies.
    static func value(of archive: URL) -> Data? {
        guard AppSettings.quarantineMode != .no else { return nil }
        let size = getxattr(archive.path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(archive.path, attribute, $0.baseAddress, size, 0, 0) }
        return read > 0 ? data : nil
    }

    private static func apply(_ value: Data, to file: URL) {
        if AppSettings.quarantineMode == .office && !officeExtensions.contains(file.pathExtension.lowercased()) { return }
        _ = value.withUnsafeBytes { setxattr(file.path, attribute, $0.baseAddress, value.count, 0, 0) }
    }

    /// Paths 7-Zip reported as extracted (-bb1: "- path"), relative to the output folder.
    static func extractedPaths(_ result: CommandResult) -> [String] {
        result.output.split(whereSeparator: \.isNewline).compactMap { raw in
            // Progress output ("  0%\u{8}\u{8}…") can precede the name on the same line.
            let line = raw.split(separator: "\u{8}", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            let t = line.drop(while: { $0 == " " })
            return t.hasPrefix("- ") ? String(t.dropFirst(2)) : nil
        }
    }

    /// Marks the files of an extraction into `destination`; `stripPrefix` removes
    /// a leading archive folder (selection extracted relative to it).
    static func propagate(from archive: URL, result: CommandResult, destination: URL, stripPrefix: String = "") {
        guard let v = value(of: archive) else { return }
        let prefix = stripPrefix.isEmpty ? "" : stripPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/"
        for p in extractedPaths(result) {
            var rel = p
            if !prefix.isEmpty {
                guard rel.hasPrefix(prefix) else { continue }
                rel = String(rel.dropFirst(prefix.count))
            }
            var file = destination.appendingPathComponent(rel)
            // "Extract without paths": files land directly in the destination.
            if !FileManager.default.fileExists(atPath: file.path) {
                file = destination.appendingPathComponent((rel as NSString).lastPathComponent)
            }
            apply(v, to: file)
        }
    }

    /// Marks `url` and everything inside it (a folder created by the extraction).
    static func propagateRecursively(from archive: URL, to url: URL) {
        guard let v = value(of: archive) else { return }
        apply(v, to: url)
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        while let f = e?.nextObject() as? URL { apply(v, to: f) }
    }

    /// Marks given files (temp copies opened in other apps).
    static func propagate(from archive: URL, to files: [URL]) {
        guard let v = value(of: archive) else { return }
        for f in files {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir)
            if isDir.boolValue { propagateRecursively(from: archive, to: f) } else { apply(v, to: f) }
        }
    }
}

/// Guards against adding an archive to itself (drop, Add dialog, Finder "Add to").
enum SelfAdd {
    /// Identity of a file: its file-system resource identifier (inode), after resolving symlinks.
    static func identity(_ url: URL) -> NSObject? {
        let resolved = url.resolvingSymlinksInPath()
        return (try? resolved.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }

    static func isSame(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL == b.resolvingSymlinksInPath().standardizedFileURL { return true }
        guard let ia = identity(a), let ib = identity(b) else { return false }
        return ia.isEqual(ib)
    }

    /// Splits `files` into those to add and those that are one of `archives`.
    static func split(_ files: [URL], archives: [URL]) -> (add: [URL], skipped: [URL]) {
        var add: [URL] = [], skipped: [URL] = []
        for f in files {
            if archives.contains(where: { isSame(f, $0) }) { skipped.append(f) } else { add.append(f) }
        }
        return (add, skipped)
    }

    @MainActor static func showCannotAdd(window: NSWindow?) {
        Prompts.showError(SevenZipError.failed(code: 0, message: String(localized: "Can't add an archive to itself.")),
                          title: String(localized: "Cannot add files"), window: window)
    }

    @MainActor static func showSkipped(_ skipped: [URL], window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Can't add an archive to itself.")
        alert.informativeText = String(localized: "This item was skipped:") + "\n" + skipped.map(\.lastPathComponent).joined(separator: "\n")
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
