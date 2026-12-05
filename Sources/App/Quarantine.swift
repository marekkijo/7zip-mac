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

    /// Before extracting into `folder`: what is there now, or nil if the archive
    /// passes no quarantine on. `names` are the top-level items the extraction
    /// writes (nil = unknown: the whole folder is recorded).
    static func snapshot(for archive: URL, of folder: URL, names: Set<String>?) async -> FolderSnapshot? {
        guard value(of: archive) != nil else { return nil }
        return await Task.detached(priority: .userInitiated) { FolderSnapshot(of: folder, names: names) }.value
    }

    /// Marks what the extraction created or replaced since `snapshot`, under
    /// whatever name it got (auto rename), and nothing else.
    static func propagate(from archive: URL, since snapshot: FolderSnapshot?) async {
        guard let snapshot, let v = value(of: archive) else { return }
        let files = await Task.detached(priority: .userInitiated) { snapshot.changes() }.value
        for f in files { apply(v, to: f) }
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
